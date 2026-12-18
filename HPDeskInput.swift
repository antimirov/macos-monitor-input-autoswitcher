import AppKit
import Foundation
import IOKit

struct DeskError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

enum Input: String {
    case usbC = "19"
    case displayPort = "15"
}

struct Desk {
    private(set) var pairedSerial: String?
    var enabled = true {
        didSet { if !enabled { pairedSerial = nil } }
    }

    mutating func request(first: Bool, second: Bool) -> Input? {
        guard enabled, second else {
            pairedSerial = nil
            return nil
        }
        if first { return pairedSerial == nil ? .usbC : nil }
        return pairedSerial == nil ? nil : .displayPort
    }

    func target(in list: String, for input: Input) throws -> String {
        // The direct DDC scan includes monitors on another input. Its indices
        // are NOT the indices accepted by `m1ddc display N`.
        let screens = list.split(separator: "\n").compactMap {
            $0.firstMatch(of: #/^\[\d+\]\s+(.+?)\s+\(([a-zA-Z0-9-]+)\)/#)
        }
        let matches = screens.filter { $0.1 == "HP E273q" }
        guard matches.count == 1, let match = matches.first,
              screens.filter({ $0.2 == match.2 }).count == 1 else {
            throw DeskError("No unique HP E273q with a usable DDC serial")
        }
        if input == .usbC {
            guard screens.contains(where: { $0.1 == "HP E27m G4" }) else {
                throw DeskError("First HP not yet present in DDC scan")
            }
        } else if String(match.2) != pairedSerial {
            throw DeskError("E273q changed since arrival; refusing to switch it")
        }
        return String(match.2)
    }

    mutating func sent(_ input: Input, to serial: String) {
        pairedSerial = input == .usbC ? serial : nil
    }
}

func ddc(_ arguments: [String]) throws -> String {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/m1ddc")
    task.arguments = arguments
    let pipe = Pipe()
    task.standardOutput = pipe
    try task.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else {
        throw DeskError("m1ddc failed (status \(task.terminationStatus))")
    }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func hubs() throws -> (first: Bool, second: Bool) {
    var iterator: io_iterator_t = 0
    let status = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator)
    guard status == KERN_SUCCESS else { throw DeskError("USB enumeration failed: \(status)") }
    // IOKit returns success with a null iterator when no USB devices match.
    if iterator == IO_OBJECT_NULL { return (false, false) }
    defer { IOObjectRelease(iterator) }
    var products = Set<Int>()
    while case let device = IOIteratorNext(iterator), device != 0 {
        defer { IOObjectRelease(device) }
        func number(_ key: String) -> Int? {
            IORegistryEntryCreateCFProperty(device, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Int
        }
        if number("idVendor") == 1008, let product = number("idProduct") {
            products.insert(product)
        }
    }
    guard IOIteratorIsValid(iterator) != 0 else { throw DeskError("USB devices changed during scan") }
    // HP USB hub product IDs observed on these models, independent of video input.
    return (products.contains(2694), products.contains(6215) || products.contains(1568))
}

@MainActor
final class Agent {
    private var desk = Desk()
    private var pending: DispatchWorkItem?
    private var sleeping = false
    private let worker = DispatchQueue(label: "local.hp-desk-input.ddc")
    private var revision = 0
    private var writing = false
    private var adopting = false
    private let status = DeskStatus()
    private var dashboard: Dashboard?

    private func syncPreference() {
        let enabled = DeskSettings.enabled
        guard enabled != status.enabled else { return }
        status.enabled = enabled
        desk.enabled = enabled
        adopting = false
        status.problem = nil
        dashboard?.refresh()
        NSLog("Automatic switching \(enabled ? "enabled" : "paused")")
        schedule()
    }

    func schedule(retries: Int = 2) {
        revision += 1
        pending?.cancel()
        guard !sleeping else { return }
        let work = DispatchWorkItem { [weak self] in self?.update(retries: retries) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func update(retries: Int) {
        guard !sleeping, !writing else { return }
        defer { dashboard?.refresh() }
        do {
            let connected = try hubs()
            status.connected = connected
            status.problem = nil
            desk.enabled = DeskSettings.enabled
            if !connected.first || !connected.second { adopting = false }
            guard let input = desk.request(first: connected.first, second: connected.second) else { return }
            let token = revision
            worker.async { [desk] in
                let scan = Result { try desk.target(in: ddc(["display", "list", "all"]), for: input) }
                DispatchQueue.main.async {
                    guard token == self.revision, !self.sleeping, DeskSettings.enabled else { return }
                    do {
                        let serial = try scan.get()
                        guard try hubs() == connected else { self.schedule(); return }
                        if self.adopting && input == .usbC {
                            self.adopting = false
                            self.desk.sent(input, to: serial)
                            NSLog("Adopted connected HP pair without an input command")
                            return
                        }
                        self.send(input, serial: serial, token: token)
                    } catch { self.failed(error, retries: retries) }
                }
            }
        } catch {
            status.connected = nil
            failed(error, retries: retries)
        }
    }

    private func failed(_ error: Error, retries: Int) {
        status.problem = String(describing: error)
        dashboard?.refresh()
        NSLog("Desk input: \(error)")
        if retries > 0 { schedule(retries: retries - 1) }
    }

    private func send(_ input: Input, serial: String, token: Int) {
        writing = true
        worker.async {
            let result = Result { () -> Bool in
                guard DeskSettings.enabled else { return false }
                let reply = try ddc(["display", "serial=\(serial)", "set", "input", input.rawValue])
                guard reply == "Writing \(input.rawValue)" else { throw DeskError("Unexpected DDC write response") }
                return true
            }
            DispatchQueue.main.async {
                self.writing = false
                if self.revision != token { self.schedule() }
                do {
                    guard try result.get() else { return }
                    self.status.lastRequest = (input, Date())
                    if !self.sleeping && DeskSettings.enabled { self.desk.sent(input, to: serial) }
                    NSLog("E273q: sent \(input) request (no input readback)")
                } catch { self.failed(error, retries: 0) }
            }
        }
    }

    func watch(showDashboard: Bool) throws {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true).appendingPathComponent("HPDeskInput")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let lock = open(folder.appendingPathComponent("watch.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw DeskError("Cannot open watcher lock") }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            guard errno == EWOULDBLOCK else { throw DeskError("Cannot lock watcher") }
            DistributedNotificationCenter.default().postNotificationName(DeskSettings.openDashboard, object: nil,
                                                                          userInfo: nil, deliverImmediately: true)
            return
        }
        let handoff = folder.appendingPathComponent("upgrade")
        if let date = try? handoff.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
            try FileManager.default.removeItem(at: handoff)
            adopting = abs(date.timeIntervalSinceNow) < 60 && DeskSettings.enabled
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        dashboard = Dashboard(status: status, showAtLaunch: showDashboard) { [weak self] value in
            DeskSettings.setFromDashboard(value)
            self?.syncPreference()
        }
        app.delegate = dashboard
        let preference = DeskSettings.defaults.observe(\.deskPaused, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in self?.syncPreference() }
        }
        defer { preference.invalidate() }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            throw DeskError("Cannot create USB notification port")
        }
        defer { IONotificationPortDestroy(port) }
        IONotificationPortSetDispatchQueue(port, .main)
        let callback: IOServiceMatchingCallback = { context, iterator in
            // Draining the iterator re-arms the IOKit notification.
            while case let object = IOIteratorNext(iterator), object != 0 { IOObjectRelease(object) }
            if let context {
                let agent = Unmanaged<Agent>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { agent.schedule() }
            }
        }
        var iterators: [io_iterator_t] = []
        defer { for iterator in iterators { IOObjectRelease(iterator) } }
        for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let context = Unmanaged.passUnretained(self).toOpaque()
            let status = IOServiceAddMatchingNotification(port, event, IOServiceMatching("IOUSBHostDevice"),
                                                           callback, context, &iterator)
            guard status == KERN_SUCCESS else { throw DeskError("USB notification setup failed: \(status)") }
            iterators.append(iterator)
            callback(context, iterator)
        }
        let center = NSWorkspace.shared.notificationCenter
        let sleep = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                self.sleeping = true
                self.adopting = false
                self.schedule()
                self.desk = Desk()
            }
        }
        let wake = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                self.sleeping = false
                self.syncPreference()
                self.schedule()
            }
        }
        defer { center.removeObserver(sleep); center.removeObserver(wake) }
        NSLog("Watching HP desk USB connections")
        app.run()
    }
}

func selfTest() throws {
    let list = "[1] HP E27m G4 (FIRST)\n[2] HP E273q (SECOND) - no matching macOS display"
    var desk = Desk()
    guard desk.request(first: false, second: true) == nil,
          desk.request(first: true, second: true) == .usbC,
          try desk.target(in: list, for: .usbC) == "SECOND" else { throw DeskError("Arrival test failed") }
    desk.sent(.usbC, to: "SECOND")
    guard desk.request(first: true, second: true) == nil,
          desk.request(first: false, second: true) == .displayPort,
          try desk.target(in: "[1] HP E273q (SECOND)", for: .displayPort) == "SECOND"
    else { throw DeskError("Departure test failed") }
    for invalid in ["[1] HP E273q (OTHER)", list + "\n[3] HP E273q (OTHER)", "[1] HP E27m G4 (FIRST)"] {
        do { _ = try desk.target(in: invalid, for: .displayPort) }
        catch is DeskError { continue }
        throw DeskError("Unsafe target accepted")
    }
    guard desk.request(first: true, second: false) == nil,
          desk.request(first: false, second: true) == nil else { throw DeskError("Detach test failed") }
    desk.sent(.usbC, to: "SECOND")
    guard desk.request(first: false, second: false) == nil,
          desk.request(first: true, second: true) == .usbC else { throw DeskError("Reconnect test failed") }
        desk.sent(.usbC, to: "SECOND")
        desk.enabled = false
        guard desk.request(first: false, second: true) == nil,
            desk.request(first: true, second: true) == nil else { throw DeskError("Pause test failed") }
        desk.enabled = true
        guard desk.request(first: false, second: true) == nil,
            desk.request(first: true, second: true) == .usbC else { throw DeskError("Resume test failed") }
    print("Desk transition and target checks passed")
}

@main
struct HPDeskInput {
    private static func prepareSettings() throws {
        #if NATIVE_CONTROLS
        guard let group = Bundle.main.object(forInfoDictionaryKey: "DeskAppGroup") as? String,
              !group.hasPrefix("."),
              FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil,
              DeskSettings.defaults !== UserDefaults.standard else {
            throw DeskError("HP Desk Input cannot access its shared Control Center settings")
        }
        if DeskSettings.defaults.object(forKey: "deskPaused") == nil {
            DeskSettings.defaults.deskPaused = UserDefaults.standard.deskPaused
        }
        #endif
    }

    @MainActor static func main() {
        do {
            switch Array(CommandLine.arguments.dropFirst()) {
            case ["--watch"], []:
                try prepareSettings()
                try Agent().watch(showDashboard: CommandLine.arguments.count == 1)
            case ["--check-settings"]:
                try prepareSettings()
                print("Automatic switching: \(DeskSettings.enabled ? "enabled" : "paused")")
            case ["--self-test"]: try selfTest()
            case ["--ui-test"]:
                NSApplication.shared.setActivationPolicy(.accessory)
                try Dashboard(status: DeskStatus(), showAtLaunch: false, setEnabled: { _ in }).checkPresentation()
            case ["--check"]:
                let connected = try hubs()
                print("HP USB hubs: first=\(connected.first) second=\(connected.second)")
                _ = try Desk().target(in: ddc(["display", "list", "all"]), for: .usbC)
                print("HP pair found; E273q uniquely addressable. No command sent.")
            default: throw DeskError("Use --check, --self-test or --watch")
            }
        } catch {
            FileHandle.standardError.write(Data("Desk input: \(error)\n".utf8))
            exit(1)
        }
    }
}
