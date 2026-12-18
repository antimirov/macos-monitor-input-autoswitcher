import CoreGraphics
import Foundation

struct TestError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func check(_ result: CGError, _ operation: String) throws {
    guard result == .success else { throw TestError("\(operation): \(result.rawValue)") }
}

func singleMode(_ modes: [CGDisplayMode], hz: Double) throws -> CGDisplayMode {
    let matches = modes.filter {
        $0.width == 2560 && $0.height == 1440 && $0.pixelWidth == 2560 &&
        $0.pixelHeight == 1440 && abs($0.refreshRate - hz) < 0.1 && $0.isUsableForDesktopGUI()
    }
    guard matches.count == 1 else { throw TestError("Expected one native QHD \(hz) Hz mode") }
    return matches[0]
}

func test() throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard arguments.isEmpty || arguments == ["--apply"] else {
        throw TestError("Usage: swift test-refresh.swift [--apply]")
    }
    var ids = [CGDirectDisplayID](repeating: 0, count: 8)
    var count: UInt32 = 0
    try check(CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count), "List displays")
    let targets = ids.prefix(Int(count)).filter {
        CGDisplayVendorNumber($0) == 8718 && CGDisplayModelNumber($0) == 14163
    }
    guard targets.count == 1, let id = targets.first,
          CGDisplayIsBuiltin(CGMainDisplayID()) != 0, CGDisplayIsBuiltin(id) == 0,
          CGDisplayIsActive(id) != 0, CGDisplayIsInMirrorSet(id) == 0,
          let original = CGDisplayCopyDisplayMode(id),
          let modes = CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode] else {
        throw TestError("Need one independent HP E27m G4 and the built-in screen as main")
    }
    _ = try singleMode([original], hz: 75)
    let target = try singleMode(modes, hz: 60)
    print("HP E27m G4: QHD 75 Hz (mode \(original.ioDisplayModeID)) -> QHD 60 Hz (mode \(target.ioDisplayModeID))")
    guard !arguments.isEmpty else {
        print("Preflight only. Pass --apply for a three-second, app-only test.")
        return
    }

    var config: CGDisplayConfigRef?
    try check(CGBeginDisplayConfiguration(&config), "Begin configuration")
    guard let config else { throw TestError("Missing configuration") }
    let staged = CGConfigureDisplayWithDisplayMode(config, id, target, nil)
    if staged != .success {
        let cancelled = CGCancelDisplayConfiguration(config)
        throw TestError("Stage mode: \(staged.rawValue); cancel: \(cancelled.rawValue)")
    }
    // Quartz restores the login session's configuration when this process exits.
    try check(CGCompleteDisplayConfiguration(config, .forAppOnly), "Apply app-only mode")
    Thread.sleep(forTimeInterval: 3)
    guard let observed = CGDisplayCopyDisplayMode(id),
          observed.ioDisplayModeID == target.ioDisplayModeID,
          CGDisplayIsActive(id) != 0, CGDisplayIsInMirrorSet(id) == 0 else {
        throw TestError("Requested independent display mode not observed")
    }
    _ = try singleMode([observed], hz: 60)
    print("Observed independent HP E27m G4 at 60 Hz. Exiting to release temporary mode.")
}

do {
    try test()
} catch {
    FileHandle.standardError.write(Data("Refresh test failed: \(error)\n".utf8))
    exit(1)
}
