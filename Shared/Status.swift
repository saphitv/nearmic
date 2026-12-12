import Foundation

struct PairedDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let isPad: Bool
    let connected: Bool
    let selected: Bool

    var summary: String { selected ? "Selected" : connected ? "Ready" : "Offline" }
}

struct Status: Equatable {
    var devices: [PairedDevice] = []
    var activeDevice: PairedDevice? { devices.first(where: { $0.selected }) }
    var fallback = UserDefaults.standard.bool(forKey: "automaticFallback")
    var standby: Bool { connected && peer == .standby }
    var paired = false
    var macs: [PairedMac] = []
    var scanIssue: String?
    var connected = false
    var muted = UserDefaults.standard.bool(forKey: "muted")
    var peer: Packet = .unavailable
    var available = false
    var pairing = false
    var code: String?
    var problem: String?
    var live: Bool { connected && available && peer == .live && !muted }
    var local: Packet { available ? (muted ? .muted : .live) : .unavailable }

    mutating func toggle() {
        muted.toggle()
        UserDefaults.standard.set(muted, forKey: "muted")
    }
}

func level(_ data: Data) -> Double {
    let peak = data.withUnsafeBytes { raw in
        var peak = 0
        for offset in stride(from: 0, to: raw.count - 1, by: 2) {
            peak = max(peak, abs(Int(raw.loadUnaligned(fromByteOffset: offset, as: Int16.self))))
        }
        return peak
    }
    return min(1, sqrt(Double(peak) / 15000))
}
