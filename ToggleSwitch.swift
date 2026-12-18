import Foundation

@main
struct ToggleSwitch {
    private static let host = "local.hp-desk-input"

    static func main() throws {
        switch Array(CommandLine.arguments.dropFirst()) {
        case ["--self-test"]:
            try selfTest()
        case []:
            let folder = Bundle.main.bundleURL.deletingLastPathComponent()
            guard let bundle = Bundle(url: folder.appendingPathComponent("HP Desk Input.app")),
                  bundle.bundleIdentifier == host,
                  bundle.object(forInfoDictionaryKey: "DeskAppGroup") == nil else {
                NSLog("HP Auto Switch requires the local HP Desk Input app")
                exit(1)
            }
            try toggle(domain: host)
        default:
            guard CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--test-domain",
                  let id = UUID(uuidString: CommandLine.arguments[2]) else { exit(1) }
            try toggle(domain: "local.hp-switch-test.\(id.uuidString)")
        }
    }

    private static func toggle(domain: String) throws {
        guard let defaults = UserDefaults(suiteName: domain) else { throw CocoaError(.fileWriteUnknown) }
        defaults.deskPaused.toggle()
    }

    private static func selfTest() throws {
        let id = UUID()
        let domain = "local.hp-switch-test.\(id.uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        for paused in [true, false] {
            let changed = DispatchSemaphore(value: 0)
            let observation = defaults.observe(\.deskPaused, options: [.new]) { settings, _ in
                if settings.deskPaused == paused { changed.signal() }
            }
            defer { observation.invalidate() }
            let action = Process()
            action.executableURL = Bundle.main.executableURL
            action.arguments = ["--test-domain", id.uuidString]
            try action.run()
            action.waitUntilExit()
            guard action.terminationStatus == 0, changed.wait(timeout: .now() + 3) == .success,
                  defaults.deskPaused == paused else { throw CocoaError(.fileReadUnknown) }
        }
        print("Separate process pause and resume notifications passed")
    }
}