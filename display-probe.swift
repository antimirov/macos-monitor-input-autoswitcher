import CoreGraphics
import Foundation
import IOKit

struct ProbeError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func reportDisplays() throws {
    var count: UInt32 = 0
    let query = CGGetOnlineDisplayList(0, nil, &count)
    guard query == .success else {
        throw ProbeError("Cannot count online displays: \(query.rawValue)")
    }
    var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
    let result = CGGetOnlineDisplayList(count, &displays, &count)
    guard result == .success else {
        throw ProbeError("Cannot list online displays: \(result.rawValue)")
    }

    var independent = 0
    for id in displays.prefix(Int(count)) {
        let builtIn = CGDisplayIsBuiltin(id) != 0
        let active = CGDisplayIsActive(id) != 0
        let mirrored = CGDisplayIsInMirrorSet(id) != 0
        if !builtIn && active && !mirrored { independent += 1 }
        let kind = builtIn ? "Built-in" : "External"
        let state = !active ? "inactive" : mirrored ? "mirrored" : "independent"
        var timing = "mode unavailable"
        if let mode = CGDisplayCopyDisplayMode(id) {
            timing = "\(mode.pixelWidth)x\(mode.pixelHeight)"
            if mode.refreshRate > 0 {
                timing += String(format: " @ %.2f Hz", mode.refreshRate)
            }
        }
        print("\(kind): \(timing), \(state)")
    }
    print("Active non-mirrored external displays (including virtual): \(independent)")
}

func reportLinks() throws {
    guard let matching = IOServiceMatching("IOPortTransportStateDisplayPort") else {
        throw ProbeError("Cannot create DisplayPort registry query")
    }
    var iterator: io_iterator_t = 0
    let result = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
    guard result == KERN_SUCCESS else {
        throw ProbeError("Cannot enumerate DisplayPort transports: \(result)")
    }
    defer { IOObjectRelease(iterator) }

    var found = false
    while case let port = IOIteratorNext(iterator), port != IO_OBJECT_NULL {
        defer { IOObjectRelease(port) }
        func property(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(port, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue()
        }
        if property("Active") as? Bool == false { continue }
        found = true
        let path = property("TransportDescription") as? String ?? "Unknown port"
        let name = property("ProductName") as? String ?? "Unknown monitor"
        print("\n\(path): \(name)")
        for key in ["Active", "Tunneled", "LaneCount", "LinkRateDescription",
                    "SinkCount", "BranchDeviceID"] {
            print("  \(key): \(property(key) ?? "not published")")
        }
        // A branch identifier or sink count alone does not establish MST support.
        let cached = property("dpcd-registers") != nil
        print("  Cached DPCD on port: \(cached ? "present (not decoded)" : "not published")")
    }
    guard IOIteratorIsValid(iterator) != 0 else {
        throw ProbeError("Display connections changed during enumeration; rerun the probe")
    }
    if !found { print("No active DisplayPort transport published in the registry.") }
}

do {
    try reportDisplays()
    try reportLinks()
} catch {
    FileHandle.standardError.write(Data("Display probe failed: \(error)\n".utf8))
    exit(1)
}
