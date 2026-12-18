// Offline model of one DP 1.2 branch. No display APIs, device access or wire I/O.
enum Timing: Int {
    // QHD detailed timings from the two HPs' cached EDIDs, including blanking.
    case qhd60 = 241_500
    case qhd75 = 296_000

    var pbn: Int {
        // 24-bit RGB, 0.6% peak margin, 6.75 Mbit/s per payload bandwidth number.
        roundedUp(rawValue * 24 * 1006, over: 6_750_000)
    }
}

func roundedUp(_ numerator: Int, over denominator: Int) -> Int {
    (numerator + denominator - 1) / denominator
}

enum Port: String {
    case local = "HP E27m G4"
    case downstream = "HP E273q"

    var modes: [Timing] {
        self == .local ? [.qhd60, .qhd75] : [.qhd60]
    }
}

struct Payload: Equatable {
    let port: Port
    let timing: Timing
    let slots: ClosedRange<Int>
}

enum AllocationError: Error, Equatable {
    case unsupportedMode(Port)
    case insufficientSlots(required: Int)
}

struct Branch {
    enum HBR2: Int {
        // 5.4 Gbit/s per lane, 8b/10b encoding, 64 slots, slot zero reserved.
        case twoLanes = 2, fourLanes = 4
        var pbnPerSlot: Int { rawValue * 10 }
    }

    let link: HBR2
    private(set) var active: [Payload] = []

    mutating func configure(local: Timing, downstream: Timing?) throws {
        var pending: [Payload] = []
        var used = 0
        for (port, mode) in [(Port.local, Optional(local)), (.downstream, downstream)] {
            guard let timing = mode else { continue }
            guard port.modes.contains(timing) else {
                throw AllocationError.unsupportedMode(port)
            }
            let slots = roundedUp(timing.pbn, over: link.pbnPerSlot)
            let end = used + slots
            guard end <= 63 else { throw AllocationError.insufficientSlots(required: end) }
            pending.append(Payload(port: port, timing: timing, slots: (used + 1)...end))
            used = end
        }
        // Model the allocation change trigger: no partial table on failure.
        active = pending
    }
}

func run() throws {
    print("Simulated MST source, HBR2, 2560x1440, RGB 8 bpc, no DSC")
    for link in [Branch.HBR2.fourLanes, .twoLanes] {
        var branch = Branch(link: link)
        try branch.configure(local: .qhd75, downstream: nil)
        for first in [Timing.qhd75, .qhd60] {
            let previous = branch.active
            let hz = first == .qhd75 ? 75 : 60
            print("\(link.rawValue) lanes, \(hz) + 60 Hz:", terminator: " ")
            do {
                try branch.configure(local: first, downstream: .qhd60)
                print("allocated \(branch.active.reduce(0) { $0 + $1.slots.count })/63 slots")
                for (index, stream) in branch.active.enumerated() {
                    print("  VC \(index + 1): \(stream.port.rawValue), \(stream.timing.pbn) PBN, slots \(stream.slots)")
                }
            } catch AllocationError.insufficientSlots(let required) {
                guard branch.active == previous else { throw SimulationError.partialCommit }
                print("rejected (\(required)/63 slots); previous allocation preserved")
            }
        }
    }
}

enum SimulationError: Error { case partialCommit }
try run()
