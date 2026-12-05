import Foundation
import Combine

@MainActor
final class PetStore: ObservableObject {
    @Published private(set) var pet: Pet?
    @Published var errorMessage: String?

    private let notifications = NotificationManager()
    private var notificationTask: Task<Void, Never>?
    private var saveURL: URL?
    private var loadFailed = false

    init() {
        do {
            let directory = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true
            )
            let url = directory.appendingPathComponent("mascota.json")
            saveURL = url
            if FileManager.default.fileExists(atPath: url.path) {
                pet = try JSONDecoder().decode(Pet.self, from: Data(contentsOf: url))
                refresh()
                scheduleNotifications()
            }
        } catch {
            loadFailed = true
            errorMessage = "No se pudo leer el guardado. Lo he conservado sin sobrescribirlo. \(error.localizedDescription)"
        }
    }

    func createPet(name: String) {
        guard !loadFailed else {
            errorMessage = "Primero hay que recuperar el archivo guardado; no voy a sobrescribir tu mascota."
            return
        }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, pet == nil else { return }
        pet = Pet(name: String(clean.prefix(20)))
        save()
        scheduleNotifications()
    }

    func refresh() {
        guard var current = pet else { return }
        current.advance(to: Date())
        pet = current
        save()
    }

    func enterBackground() {
        refresh()
        scheduleNotifications()
    }

    func perform(_ action: CareAction) {
        guard var current = pet else { return }
        current.perform(action)
        pet = current
        save()
        scheduleNotifications()
    }

    private func save() {
        guard let pet, let saveURL, !loadFailed else { return }
        do {
            let data = try JSONEncoder().encode(pet)
            try data.write(to: saveURL, options: .atomic)
        } catch {
            errorMessage = "No se pudo guardar: \(error.localizedDescription)"
        }
    }

    private func scheduleNotifications() {
        guard let pet else { return }
        // Una cola evita que un aviso antiguo sustituya al más reciente.
        let previous = notificationTask
        notificationTask = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            do {
                try await self.notifications.update(for: pet)
            } catch {
                self.errorMessage = "No se pudieron preparar los avisos: \(error.localizedDescription)"
            }
        }
    }

    func enableNotifications() async {
        do {
            if try await notifications.requestPermission() {
                scheduleNotifications()
            } else {
                errorMessage = "Los avisos están desactivados. Puedes activarlos en Ajustes > Notificaciones > MiMascota."
            }
        } catch {
            errorMessage = "No se pudo pedir permiso: \(error.localizedDescription)"
        }
    }

    #if DEBUG
    func sendTestNotification() async {
        await enableNotifications()
        do { try await notifications.sendTest() }
        catch { errorMessage = "No se pudo enviar el aviso de prueba: \(error.localizedDescription)" }
    }
    #endif
}
