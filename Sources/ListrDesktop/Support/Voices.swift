import Foundation

// Every voice Listr can read with, in one list: the Piper voices found on disk, the ready-made
// command presets, the macOS voice and a custom command. Settings and the voicing screen both
// pick from it.
enum VoiceChoice: Hashable {
    case piper(String)  // model path
    case preset(String) // preset id
    case system
    case custom
}

struct VoiceOption: Identifiable, Hashable {
    let choice: VoiceChoice
    let name: String
    /// One line under the name: the engine and what to expect of it.
    let detail: String
    /// Sends the text of the book to a server.
    var isOnline = false

    var id: VoiceChoice { choice }
}

extension ConversionStore {
    var voiceOptions: [VoiceOption] {
        installedPiperVoices.map { VoiceOption(choice: .piper($0.id), name: Self.speakerName($0.name), detail: "Piper, fast") }
            + CommandPreset.groups.flatMap { group in
                group.presets.map { VoiceOption(choice: .preset($0.id), name: $0.name, detail: group.detail, isOnline: group.isOnline) }
            }
            + [
                VoiceOption(choice: .system, name: "macOS voice", detail: "Built in, chosen in Settings"),
                VoiceOption(choice: .custom, name: "Custom command", detail: "Your own program, set up in Settings")
            ]
    }

    /// "ru_RU-irina-medium" → "Irina": Piper names its files language-speaker-quality.
    static func speakerName(_ fileName: String) -> String {
        let parts = fileName.split(separator: "-")
        return parts.count >= 3 ? parts[1].capitalized : fileName
    }

    var voiceChoice: VoiceChoice {
        switch selectedEngine {
        case .piper:
            return .piper(piperModelPath)
        case .system:
            return .system
        case .custom:
            let preset = CommandPreset.all.first { $0.command == customCommand }
            return preset.map { .preset($0.id) } ?? .custom
        }
    }

    func select(_ choice: VoiceChoice) {
        switch choice {
        case .piper(let path):
            if let voice = installedPiperVoices.first(where: { $0.id == path }) {
                selectPiperVoice(voice)
            }
            selectedEngine = .piper
        case .preset(let id):
            guard let preset = CommandPreset.all.first(where: { $0.id == id }) else { return }
            customCommand = preset.command
            customOutputExtension = preset.fileExtension
            selectedEngine = .custom
        case .system:
            selectedEngine = .system
        case .custom:
            // Start from a blank command unless one is already being edited.
            if CommandPreset.all.contains(where: { $0.command == customCommand }) {
                customCommand = ""
            }
            selectedEngine = .custom
        }
    }

    var isSelectedEngineReady: Bool {
        switch selectedEngine {
        case .system: true
        case .piper: isPiperReady
        case .custom: isCustomCommandReady
        }
    }
}

// Ready-made command lines for the engines worth reaching for on Russian text.
struct CommandPreset: Identifiable {
    let id: String
    let name: String
    let command: String
    let fileExtension: String

    struct Group {
        let title: String
        /// Said under each voice of the group.
        let detail: String
        var isOnline = false
        let presets: [CommandPreset]
    }

    /// Models that run from the project's own tool folder; offered only when installed there.
    private static func local(venv: String, script: String, voices: [(id: String, name: String)]) -> [CommandPreset] {
        let root = ConversionStore.defaultProjectRoot
        let python = root.appendingPathComponent(".tools/\(venv)/bin/python").path
        // The scripts sit in the project, and a copy travels inside the app.
        let script = [root, Bundle.main.resourceURL].compactMap { $0?.appendingPathComponent("script/\(script)").path }
            .first { FileManager.default.fileExists(atPath: $0) } ?? ""
        guard FileManager.default.isExecutableFile(atPath: python), !script.isEmpty else {
            return []
        }
        return voices.map { voice in
            CommandPreset(
                id: "\(venv)-\(voice.id)",
                name: voice.name,
                command: "'\(python)' '\(script)' {text_file} {output} \(voice.id)",
                fileExtension: "wav"
            )
        }
    }

    private static func edge(_ voice: String, _ name: String) -> CommandPreset {
        CommandPreset(
            id: "edge-\(voice)",
            name: name,
            command: "edge-tts --voice \(voice) --file {text_file} --write-media {output}",
            fileExtension: "mp3"
        )
    }

    static let silero = local(venv: "silero-venv", script: "silero_tts.py", voices: [
        ("xenia", "Xenia"), ("baya", "Baya"), ("kseniya", "Kseniya"), ("eugene", "Eugene"), ("aidar", "Aidar")
    ])

    static let groups: [Group] = [
        Group(title: "Silero v5 — offline, best Russian", detail: "Silero, best at Russian", presets: silero),
        Group(
            title: "Qwen3-TTS — offline, most natural, slow",
            detail: "Qwen3, most natural, slow",
            presets: local(venv: "mlx-venv", script: "qwen_tts.py", voices: [
                ("serena", "Serena"), ("vivian", "Vivian"), ("ryan", "Ryan"), ("aiden", "Aiden")
            ])
        ),
        Group(
            title: "edge-tts — online",
            detail: "Edge, sends the book’s text to Microsoft",
            isOnline: true,
            presets: [edge("ru-RU-SvetlanaNeural", "Svetlana"), edge("ru-RU-DmitryNeural", "Dmitry")]
        )
    ].filter { !$0.presets.isEmpty }

    static let all: [CommandPreset] = groups.flatMap(\.presets)

    /// The preset a saved command came from, wherever the project or the app was at the time.
    static func matching(_ command: String, in presets: [CommandPreset]) -> CommandPreset? {
        func withoutFolders(_ command: String) -> String {
            command.replacingOccurrences(of: #"'[^']*/(\.tools|script)/"#, with: "'$1/", options: .regularExpression)
        }
        return presets.first { withoutFolders($0.command) == withoutFolders(command) }
    }
}
