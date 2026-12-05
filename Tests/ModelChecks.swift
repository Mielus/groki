import Foundation

@main
struct ModelChecks {
    static func main() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func close(_ actual: Double, _ expected: Double, _ label: String) {
            precondition(abs(actual - expected) < 0.00001, "\(label): \(actual) != \(expected)")
        }
        var awake = Pet(name: "Mochi", now: start)
        awake.advance(to: start.addingTimeInterval(7200))
        close(awake.food, 70, "Comida tras 2 h")
        close(awake.happiness, 74, "Felicidad tras 2 h")
        close(awake.energy, 68, "Energía tras 2 h")
        close(awake.hygiene, 72, "Higiene tras 2 h")
        close(awake.careHours, 2, "Cuidados tras 2 h")
        awake.advance(to: start.addingTimeInterval(7200))
        close(awake.energy, 68, "No contar dos veces")
        awake.advance(to: start)
        close(awake.energy, 68, "No contar tiempo negativo")

        var sleep = Pet(name: "Luna", now: start)
        sleep.energy = 40
        sleep.perform(.sleep, at: start)
        close(sleep.energy, 50, "Inicio del descanso")
        close(sleep.sleepUntil!.timeIntervalSince(start), 7200, "Hora de despertar")
        close(sleep.secondsUntilLow(.energy), 55200, "Aviso después del sueño")
        sleep.advance(to: start.addingTimeInterval(10800))
        precondition(!sleep.isSleeping)
        close(sleep.energy, 94, "Dos horas de sueño y una despierta")
        close(sleep.food, 65, "Comida durante sueño y vigilia")

        var neglected = Pet(name: "Sol", now: start)
        neglected.advance(to: start.addingTimeInterval(86400 * 30))
        for need in Need.allCases { close(neglected.value(for: need), 0, "Límite inferior") }
        close(neglected.careHours, 10, "No crece si está descuidada")
        neglected.perform(.feed, at: neglected.lastUpdated)
        close(neglected.food, 25, "Alimentar después de ausencia")

        var recovery = Pet(name: "Nube", now: start)
        recovery.energy = 0
        recovery.perform(.sleep, at: start)
        recovery.advance(to: start.addingTimeInterval(3600))
        close(recovery.energy, 35, "Recuperación de energía")
        close(recovery.careHours, 0.6, "Solo contar desde energía20")
        recovery.perform(.sleep, at: recovery.lastUpdated)
        precondition(!recovery.isSleeping)

        var continuous = Pet(name: "Paso a paso", now: start)
        continuous.energy = 12
        continuous.perform(.sleep, at: start)
        var offline = continuous
        for second in stride(from: 60, through: 86_400, by: 60) {
            continuous.advance(to: start.addingTimeInterval(Double(second)))
        }
        offline.advance(to: start.addingTimeInterval(86400))
        for need in Need.allCases {
            close(continuous.value(for: need), offline.value(for: need), "Abierta o cerrada")
        }
        close(continuous.careHours, offline.careHours, "Mismo crecimiento abierta/cerrada")

        var stages = Pet(name: "Etapas", now: start)
        precondition(stages.stage == .egg)
        stages.careHours = 24; precondition(stages.stage == .baby)
        stages.careHours = 72; precondition(stages.stage == .young)
        stages.careHours = 168; precondition(stages.stage == .adult)
        for _ in 0..<10 { stages.perform(.feed, at: start) }
        close(stages.food, 100, "Límite superior")

        let data = try JSONEncoder().encode(recovery)
        let loaded = try JSONDecoder().decode(Pet.self, from: data)
        precondition(loaded.name == recovery.name && loaded.lastUpdated == recovery.lastUpdated)
        close(loaded.energy, recovery.energy, "Guardado y recuperación")
        print("OK: consumo, sueño sin conexión, avisos, crecimiento, límites y JSON.")
    }
}
