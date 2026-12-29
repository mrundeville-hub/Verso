import AVFoundation
import Foundation
import Observation

@Observable
final class ConversionStore {
    var selectedEngine: VoiceEngine {
        didSet { defaults.set(selectedEngine.rawValue, forKey: Keys.selectedEngine) }
    }

    var selectedSystemVoiceIdentifier: String {
        didSet { defaults.set(selectedSystemVoiceIdentifier, forKey: Keys.selectedSystemVoiceIdentifier) }
    }

    var piperExecutablePath: String {
        didSet { defaults.set(piperExecutablePath, forKey: Keys.piperExecutablePath) }
    }

    var piperModelPath: String {
        didSet { defaults.set(piperModelPath, forKey: Keys.piperModelPath) }
    }

    var piperConfigPath: String {
        didSet { defaults.set(piperConfigPath, forKey: Keys.piperConfigPath) }
    }

    var speed: Double {
        didSet { defaults.set(speed, forKey: Keys.speed) }
    }

    /// Folder scanned for Piper voices. Stored (not derived) so editing it refreshes the voice menu.
    var piperVoicesDirectory: String {
        didSet { defaults.set(piperVoicesDirectory, forKey: Keys.piperVoicesDirectory) }
    }

    var customCommand: String {
        didSet { defaults.set(customCommand, forKey: Keys.customCommand) }
    }

    var customOutputExtension: String {
        didSet { defaults.set(customOutputExtension, forKey: Keys.customOutputExtension) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let savedEngine = VoiceEngine(rawValue: defaults.string(forKey: Keys.selectedEngine) ?? "")
        selectedEngine = savedEngine ?? .system
        selectedSystemVoiceIdentifier = defaults.string(forKey: Keys.selectedSystemVoiceIdentifier) ?? ""
        // The folder with the voices may have been moved since these were saved.
        func savedPath(_ key: String) -> String? {
            defaults.string(forKey: key).map { Self.relocated($0, to: Self.defaultProjectRoot) }
        }
        piperExecutablePath = savedPath(Keys.piperExecutablePath) ?? Self.defaultPiperExecutablePath
        piperModelPath = savedPath(Keys.piperModelPath) ?? Self.defaultPiperModelPath
        piperConfigPath = savedPath(Keys.piperConfigPath) ?? Self.defaultPiperConfigPath
        speed = defaults.object(forKey: Keys.speed) as? Double ?? 1.0
        piperVoicesDirectory = savedPath(Keys.piperVoicesDirectory)
            ?? Self.defaultPiperVoicesDirectory
        let savedCommand = defaults.string(forKey: Keys.customCommand) ?? ""
        customCommand = CommandPreset.matching(savedCommand, in: CommandPreset.all)?.command ?? savedCommand
        customOutputExtension = defaults.string(forKey: Keys.customOutputExtension) ?? "wav"

        if savedEngine == nil {
            // Nothing chosen yet: the best Russian voice installed here, the macOS one last.
            if !customCommand.isEmpty {
                selectedEngine = .custom
            } else if let silero = CommandPreset.silero.first {
                customCommand = silero.command
                customOutputExtension = silero.fileExtension
                selectedEngine = .custom
            } else if isPiperReady {
                selectedEngine = .piper
            }
        }
        if !availableEngines.contains(selectedEngine) {
            selectedEngine = .system
        }
    }

    var installedSystemVoices: [SystemVoiceOption] {
        AVSpeechSynthesisVoice.speechVoices()
            .sorted { lhs, rhs in
                if lhs.language == rhs.language { return lhs.name < rhs.name }
                return lhs.language < rhs.language
            }
            .map(SystemVoiceOption.init)
    }

    var russianSystemVoices: [SystemVoiceOption] {
        installedSystemVoices.filter { $0.language.lowercased().hasPrefix("ru") }
    }

    var isPiperReady: Bool {
        FileManager.default.isExecutableFile(atPath: piperExecutablePath)
            && FileManager.default.fileExists(atPath: piperModelPath)
            && FileManager.default.fileExists(atPath: piperConfigPath)
    }

    var isCustomCommandReady: Bool {
        customCommand.contains("{output}")
    }

    var availableEngines: [VoiceEngine] {
        var engines: [VoiceEngine] = []
        if isPiperReady { engines.append(.piper) }
        if isCustomCommandReady { engines.append(.custom) }
        engines.append(.system)
        return engines
    }

    /// Every Piper voice sitting next to the selected one, so switching voices is a menu pick
    /// instead of editing two file paths by hand.
    var installedPiperVoices: [PiperVoiceOption] {
        let root = URL(fileURLWithPath: piperVoicesDirectory)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        ) else {
            return []
        }

        return entries
            .flatMap { entry -> [URL] in
                var isDirectory: ObjCBool = false
                FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDirectory)
                guard isDirectory.boolValue else { return [entry] }
                return (try? FileManager.default.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)) ?? []
            }
            .filter { $0.pathExtension == "onnx" }
            .compactMap { modelURL in
                let configURL = modelURL.appendingPathExtension("json")
                guard FileManager.default.fileExists(atPath: configURL.path) else { return nil }
                return PiperVoiceOption(
                    id: modelURL.path,
                    name: modelURL.deletingPathExtension().lastPathComponent,
                    configPath: configURL.path
                )
            }
            .sorted { $0.name < $1.name }
    }

    func selectPiperVoice(_ voice: PiperVoiceOption) {
        piperModelPath = voice.id
        piperConfigPath = voice.configPath
    }

    var activeConfiguration: TTSConfiguration {
        TTSConfiguration(
            engine: selectedEngine,
            systemVoiceIdentifier: selectedSystemVoiceIdentifier.isEmpty ? nil : selectedSystemVoiceIdentifier,
            piperExecutablePath: piperExecutablePath.isEmpty ? nil : piperExecutablePath,
            piperModelPath: piperModelPath.isEmpty ? nil : piperModelPath,
            piperConfigPath: piperConfigPath.isEmpty ? nil : piperConfigPath,
            customCommand: customCommand,
            customOutputExtension: customOutputExtension
        )
    }

    /// The same file under `root`, for a path into a `.tools` folder that is no longer there.
    static func relocated(_ path: String, to root: URL) -> String {
        guard !FileManager.default.fileExists(atPath: path), let tools = path.range(of: "/.tools/", options: .backwards) else { return path }
        let moved = root.path + path[tools.lowerBound...]
        return FileManager.default.fileExists(atPath: moved) ? moved : path
    }

    private static var defaultPiperExecutablePath: String {
        defaultProjectRoot
            .appendingPathComponent(".tools/piper-venv/bin/piper")
            .path
    }

    private static var defaultPiperModelPath: String {
        defaultProjectRoot
            .appendingPathComponent(".tools/piper-voices/ru_RU-irina-medium/ru_RU-irina-medium.onnx")
            .path
    }

    private static var defaultPiperConfigPath: String {
        defaultProjectRoot
            .appendingPathComponent(".tools/piper-voices/ru_RU-irina-medium/ru_RU-irina-medium.onnx.json")
            .path
    }

    private static var defaultPiperVoicesDirectory: String {
        defaultProjectRoot.appendingPathComponent(".tools/piper-voices").path
    }

    /// The folder with the neural voices when macOS keeps the app out of it, as it does with the
    /// Desktop until the user allows it. The voices are then missing from every list.
    static func lockedVoicesFolder(defaults: UserDefaults = .standard) -> URL? {
        guard let root = defaults.string(forKey: Keys.projectRoot) else { return nil }
        let tools = URL(fileURLWithPath: root).appendingPathComponent(".tools")
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: tools.path)
            return nil
        } catch CocoaError.fileReadNoPermission {
            return tools
        } catch {
            return nil // not there at all: nothing to allow
        }
    }

    /// The folder with `.tools`, where the neural voices are installed: the project the app was
    /// built in, also after the app is moved to /Applications. On a Mac without the project it is
    /// ~/Library/Application Support/ListrDesktop.
    static var defaultProjectRoot: URL {
        let files = FileManager.default
        let besideApp = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let working = URL(fileURLWithPath: files.currentDirectoryPath)
        if let project = [besideApp, working].first(where: { files.fileExists(atPath: $0.appendingPathComponent("Package.swift").path) }) {
            UserDefaults.standard.set(project.path, forKey: Keys.projectRoot)
            return project
        }
        if let saved = UserDefaults.standard.string(forKey: Keys.projectRoot), files.fileExists(atPath: saved + "/.tools") {
            return URL(fileURLWithPath: saved)
        }
        return files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ListrDesktop")
    }
}

struct PiperVoiceOption: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let configPath: String
}

struct SystemVoiceOption: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let language: String
    let quality: String

    init(_ voice: AVSpeechSynthesisVoice) {
        id = voice.identifier
        name = voice.name
        language = voice.language
        quality = switch voice.quality {
        case .premium: "Premium"
        case .enhanced: "Enhanced"
        default: "Compact"
        }
    }

    var displayName: String {
        "\(name) · \(language) · \(quality)"
    }
}

private enum Keys {
    static let selectedEngine = "conversion.selectedEngine"
    static let selectedSystemVoiceIdentifier = "conversion.selectedSystemVoiceIdentifier"
    static let piperExecutablePath = "conversion.piperExecutablePath"
    static let piperModelPath = "conversion.piperModelPath"
    static let piperConfigPath = "conversion.piperConfigPath"
    static let speed = "conversion.speed"
    static let projectRoot = "tools.projectRoot"
    static let customCommand = "conversion.customCommand"
    static let customOutputExtension = "conversion.customOutputExtension"
    static let piperVoicesDirectory = "conversion.piperVoicesDirectory"
}
