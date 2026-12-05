import SwiftUI

/// Edits a local draft and sends it to the watch only when you tap Guardar.
struct CustomizationView: View {
    @EnvironmentObject private var configurationStore: ConfigurationStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = GrokiSettings.default
    @State private var newShortcut = ""
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                HStack {
                    Spacer()
                    GrokiCharacter(state: .response(.happy), theme: draft.theme)
                        .frame(width: 120, height: 120)
                        .background(Color(red: 0.015, green: 0.055, blue: 0.10), in: RoundedRectangle(cornerRadius: 34))
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }

            Section {
                ForEach($draft.shortcuts) { $prompt in
                    TextField("Atajo", text: $prompt.text)
                }
                .onDelete { draft.shortcuts.remove(atOffsets: $0) }
                .onMove { draft.shortcuts.move(fromOffsets: $0, toOffset: $1) }
                if draft.shortcuts.count < GrokiSettings.maximumShortcuts {
                    HStack {
                        TextField("Nuevo atajo, p. ej. Recuérdame…", text: $newShortcut)
                            .onSubmit(addShortcut)
                        Button("Añadir", action: addShortcut)
                            .disabled(newShortcut.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Button("Restaurar atajos de ejemplo") { draft.shortcuts = GrokiSettings.defaultShortcuts }
                    .font(.footnote)
            } header: {
                Text("Atajos del reloj")
            } footer: {
                Text("En el reloj, desliza hacia arriba para verlos. Un atajo que termina en «…» (como «Recuérdame…») escucha tu voz y la añade al final.")
            }

            Section {
                Toggle("Leer respuestas en voz alta", isOn: $draft.voiceEnabled)
                VStack(alignment: .leading) {
                    Text("Velocidad de la voz: \(draft.speechRate.formatted(.number.precision(.fractionLength(1))))×")
                    Slider(value: $draft.speechRate, in: GrokiSettings.speechRateRange, step: 0.1) {
                        Text("Velocidad de la voz")
                    } minimumValueLabel: {
                        Image(systemName: "tortoise.fill")
                    } maximumValueLabel: {
                        Image(systemName: "hare.fill")
                    }
                }
                .disabled(!draft.voiceEnabled)
            } header: {
                Text("Voz")
            } footer: {
                Text("Voz en español de España. Si tienes AirPods conectados al reloj, sonará en ellos.")
            }

            Section {
                Toggle("Modo walkie-talkie", isOn: $draft.walkieTalkie)
                Toggle("Vibración", isOn: $draft.hapticsEnabled)
            } header: {
                Text("Hablar")
            } footer: {
                Text(draft.walkieTalkie
                     ? "Mantén pulsado, habla y suelta: se envía al instante."
                     : "Al soltar, el reloj te enseña el texto y tú confirmas si se envía.")
            }

            Section {
                Picker("Color", selection: $draft.theme) {
                    ForEach(GrokiTheme.allCases) { theme in
                        Label {
                            Text(theme.name)
                        } icon: {
                            Image(systemName: "circle.fill").foregroundStyle(GrokiPalette(theme).main)
                        }
                        .tag(theme)
                    }
                }
                .pickerStyle(.navigationLink)
                Toggle("Mostrar la última respuesta en la esfera", isOn: $draft.showReplyOnWatchFace)
            } header: {
                Text("Apariencia")
            } footer: {
                Text("La esfera oculta el texto cuando el reloj está bloqueado o lejos de la muñeca.")
            }

            Section {
                Button {
                    configurationStore.updateSettings(draft)
                    dismiss()
                } label: {
                    Text("Guardar y enviar al reloj").bold().frame(maxWidth: .infinity)
                }
            } footer: {
                Text("Se envía aunque el reloj esté lejos: lo recibirá la próxima vez que se conecte.")
            }
        }
        .navigationTitle("Personalizar Groki")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            draft = configurationStore.settings
        }
    }

    private func addShortcut() {
        let text = newShortcut.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, draft.shortcuts.count < GrokiSettings.maximumShortcuts else { return }
        draft.shortcuts.append(QuickPrompt(text: String(text.prefix(120))))
        newShortcut = ""
    }
}
