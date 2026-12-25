import SwiftUI

// Standard macOS settings form. One "Voice" menu lists every voice that is ready to use;
// the engine behind it and its options follow from that choice.
struct SettingsView: View {
    @Environment(ConversionStore.self) private var conversionStore
    @State private var preview = VoicePreviewService()

    private var voiceChoice: Binding<VoiceChoice> {
        Binding { conversionStore.voiceChoice } set: { conversionStore.select($0) }
    }

    var body: some View {
        Form {
            Section {
                Picker("Voice", selection: voiceChoice) {
                    Section("Piper — offline, fast") {
                        ForEach(conversionStore.installedPiperVoices) { voice in
                            Text(voice.name).tag(VoiceChoice.piper(voice.id))
                        }
                        // No voice found for the current model path: still a way into the Piper fields.
                        if !conversionStore.installedPiperVoices.contains(where: { $0.id == conversionStore.piperModelPath }) {
                            Text("Set up Piper…").tag(VoiceChoice.piper(conversionStore.piperModelPath))
                        }
                    }
                    ForEach(CommandPreset.groups, id: \.title) { group in
                        Section(group.title) {
                            ForEach(group.presets) { preset in
                                Text(preset.name).tag(VoiceChoice.preset(preset.id))
                            }
                        }
                    }
                    Section("Other") {
                        Text("macOS system voice").tag(VoiceChoice.system)
                        Text("Custom command…").tag(VoiceChoice.custom)
                    }
                }

                LabeledContent {
                    Label(
                        conversionStore.isSelectedEngineReady ? "Ready" : "Needs setup",
                        systemImage: conversionStore.isSelectedEngineReady ? "checkmark.circle.fill" : "exclamationmark.circle"
                    )
                    .foregroundStyle(conversionStore.isSelectedEngineReady ? Color.secondary : Color.red)
                } label: {
                    Button(preview.isRunning ? "Preparing…" : "Play a sample sentence") {
                        Task { await preview.play(configuration: conversionStore.activeConfiguration) }
                    }
                    .disabled(preview.isRunning)
                }

                if let errorMessage = preview.errorMessage {
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            } footer: {
                Text("A new voice applies to chapters converted from now on. To redo a finished book, open it and press Regenerate audio under “This book” on the right.")
                    .foregroundStyle(.secondary)
            }

            switch conversionStore.selectedEngine {
            case .system: systemOptions
            case .piper: piperOptions
            case .custom: commandOptions
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Options per engine

    private var systemOptions: some View {
        @Bindable var conversionStore = conversionStore

        return Section {
            Picker("System voice", selection: $conversionStore.selectedSystemVoiceIdentifier) {
                Text("Automatic").tag("")
                Section("Russian") {
                    ForEach(conversionStore.russianSystemVoices) { voice in
                        Text(voice.displayName).tag(voice.id)
                    }
                }
                Section("All installed") {
                    ForEach(conversionStore.installedSystemVoices) { voice in
                        Text(voice.displayName).tag(voice.id)
                    }
                }
            }
        } footer: {
            Text("Compact voices sound robotic. Better ones are free: System Settings → Accessibility → Spoken Content → System Voice → Manage Voices.")
                .foregroundStyle(.secondary)
        }
    }

    private var piperOptions: some View {
        @Bindable var conversionStore = conversionStore

        return Section {
            TextField("Voices folder", text: $conversionStore.piperVoicesDirectory)
            TextField("Piper program", text: $conversionStore.piperExecutablePath)
        } footer: {
            Text("Any .onnx voice with its .onnx.json in the voices folder appears in the Voice menu.")
                .foregroundStyle(.secondary)
        }
    }

    private var commandOptions: some View {
        @Bindable var conversionStore = conversionStore

        return Section {
            TextField("Command", text: $conversionStore.customCommand, axis: .vertical)
                .lineLimit(1...4)
                .fontDesign(.monospaced)

            TextField("Audio format", text: $conversionStore.customOutputExtension, prompt: Text("wav"))
        } footer: {
            Text("Runs once per chapter. {text_file} is the chapter text and {output} is the audio file the command must write.")
                .foregroundStyle(.secondary)
        }
    }
}
