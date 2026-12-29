import AppKit
import Observation

/// Verso ▸ Check for Updates… from the click to the new version opening. Talks through alerts: it
/// has to work with every window closed.
@MainActor
@Observable
final class UpdateStore {
    enum Phase: Equatable {
        case idle, checking, installing(AppVersion)
    }

    private(set) var phase = Phase.idle

    var menuTitle: String {
        switch phase {
        case .idle: "Check for Updates…"
        case .checking: "Checking for Updates…"
        case .installing(let version): "Installing Verso \(version)…"
        }
    }

    func check() async {
        // A binary run on its own, as by `swift run`, has no version and nothing to replace.
        guard phase == .idle, let current = Bundle.main.appVersion else { return }
        phase = .checking
        defer { phase = .idle }
        do {
            guard let update = try await UpdateService.check(current: current) else {
                alert("You have the newest Verso", "Version \(current).")
                return
            }
            let wantsIt = alert(
                "Verso \(update.version) is available",
                "You have \(current). Verso will close and open again; your books and your place in them stay."
                    + (update.notes.isEmpty ? "" : "\n\n\(update.notes.prefix(600))"),
                buttons: ["Update", "Later"]
            )
            guard wantsIt else { return }
            phase = .installing(update.version)
            try await UpdateService.install(update, over: Bundle.main.bundleURL)
            UpdateService.relaunch(Bundle.main.bundleURL)
        } catch {
            alert("Verso was not updated", error.localizedDescription)
        }
    }

    /// `true` for the first button.
    @discardableResult
    private func alert(_ title: String, _ text: String, buttons: [String] = ["OK"]) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}
