import Foundation
import Network

// Same Sender and Receiver as the apps. Only replace hardware and persistent storage.
final class Vault {
    struct Failure: Error {}
    private var saved: Data?
    func save(_ data: Data) throws { saved = data }
    func load() throws -> Data? { saved }
    func clear() throws { saved = nil }
}

final class Microphone {
    enum Permission { case granted, undetermined, denied }
    static let permission = Permission.granted
    static func requestPermission(_ callback: (Bool) -> Void) { callback(true) }
    static func observe(_ changed: @escaping (Bool?) -> Void) -> [NSObjectProtocol] { [] }
    static weak var current: Microphone?
    var enabled = false
    var onAudio: (Data) -> Void = { _ in }
    func start() throws { Self.current = self }
    var feedbackEvents: [Bool] = []
    func feedback(muted: Bool) { feedbackEvents.append(muted) }
    func stop() { if Self.current === self { Self.current = nil } }
}

struct AudioInput {
    var available = true
    static var blocks = 0
    mutating func discover() {}
    mutating func write(_ data: Data = Data()) {
        if !data.isEmpty {
            precondition(data == Flow.payload)
            Self.blocks += 1
        }
    }
}

@main
enum Flow {
    static let payload = Data(repeating: 122, count: 960)
    static let phone = Sender()
    static let pad = Sender(isPad: true)
    static var tablet = Status()
    static var probe: Channel?
    static var probeKey: LinkKey?
    static var probeStatus: Packet?
    static var previousCode: String?
    static var beforeSwitch = 0

    // A third authenticated client deliberately sends PCM while on standby.
    static func connectProbe(_ key: LinkKey) -> Channel {
        let endpoint = NWEndpoint.service(name: key.service, type: Transport.type, domain: "local.", interface: nil)
        let link = Channel(NWConnection(to: endpoint, using: Transport.parameters(key)))
        probe = link
        probeStatus = nil
        return link
    }

    static func pairProbe(_ invite: Invitation) {
        let exchange = Exchange()
        let link = connectProbe(invite.key)
        link.onReady = { [weak link] in link?.send(.offer, exchange.publicKey) }
        link.onPacket = { packet, _ in
            precondition(packet == .accepted)
            probeKey = try! exchange.derive(peer: invite.publicKey, invitation: invite.key)
            resumeProbe()
        }
        link.start()
    }

    static func resumeProbe() {
        let link = connectProbe(probeKey!)
        link.onReady = { [weak link] in
            link?.send(.phone)
            link?.status = .live
        }
        link.onPacket = { packet, _ in
            if packet != .computerName { probeStatus = packet }
        }
        link.start()
    }
    static let mac = Receiver(), mini = Receiver()
    static var second = Status()
    static let old = LinkKey.random()
    static let senderStore = Vault(), remoteStore = Vault()
    static var senderBook: Pairings?
    static var remoteBook: Pairings?
    static var mobile = Status(), desktop = Status()
    static var stage = 0
    static func main() {
        let q = Transport.queue
        q.async {
            pad.update = { tablet = $0 }
            pad.start()
            phone.update = { mobile = $0 }
            mac.update = { desktop = $0 }
            mini.update = { second = $0 }
            mini.start()
            phone.start()
            mac.start()
            tick()
        }
        q.asyncAfter(deadline: .now() + 70) {
            print("FAIL  Bonjour flow timed out in stage", stage, mobile.problem ?? "", desktop.problem ?? "")
            exit(1)
        }
        dispatchMain()
    }

    static func tick() {
        let mic = Microphone.current
        switch stage {
        case 0 where desktop.code != nil:
            phone.scan(Invitation(code: desktop.code!)!)
        case 1 where mobile.live && desktop.live:
            precondition(mic?.enabled == true && desktop.code == nil)
            mic?.onAudio(payload)
        case 2 where AudioInput.blocks == 1:
            print("PASS  Bonjour discovery, invitation, key rotation and first audio")
            phone.toggle()
            mic?.onAudio(payload)
        case 3 where desktop.peer == .muted:
            precondition(mic?.enabled == false && !desktop.live)
            phone.toggle()
        case 4 where desktop.live:
            mac.toggle()
        case 5 where mobile.peer == .muted:
            precondition(mic?.enabled == false && AudioInput.blocks == 1)
            mac.toggle()
        case 6 where mobile.live && desktop.live:
            precondition(mic?.feedbackEvents == [true, false])
            print("PASS  phone and desktop mute, unmute, feedback events and capture gate")
            mac.listen()
        case 7 where !mobile.connected: break
        case 8 where desktop.live && mobile.live:
            mic?.onAudio(payload)
        case 9 where AudioInput.blocks == 2:
            print("PASS  automatic reconnect after receiver restart")
            phone.scan(Invitation(code: second.code!)!)
        case 10 where second.live && desktop.live && mobile.macs.count == 2:
            precondition(mobile.macs[0].id != mobile.macs[1].id)
            mic?.onAudio(payload)
        case 11 where AudioInput.blocks == 4:
            mini.toggle()
        case 12 where mobile.macs[1].status == .muted:
            precondition(mobile.live && desktop.live && mic?.enabled == true)
            mic?.onAudio(payload)
        case 13 where AudioInput.blocks == 5:
            print("PASS  two Macs receive a single capture, independent mute")
            phone.toggle()
        case 14 where second.peer == .muted && desktop.peer == .muted:
            precondition(mic?.enabled == false)
            phone.toggle()
            mini.toggle()
        case 15 where desktop.live && second.live:
            phone.forget(mobile.macs[0].id)
        case 16 where desktop.code != nil && !desktop.paired:
            precondition(mobile.macs.count == 1 && mobile.live && second.live)
            print("PASS  phone forget removes only the selected Mac on both sides")
            mini.forget(second.devices[0].id)
        case 17 where second.code != nil && !mobile.paired && !second.paired:
            precondition(mic == nil)
            print("PASS  Mac forget removes the iPhone pairing on both sides")
            try! senderStore.save(old.bytes)
            try! remoteStore.save(old.bytes)
            senderBook = Pairings(phone: true, vault: senderStore)
            try! senderBook!.load()
            precondition(senderBook!.records.first?.key == old)
            try! senderBook!.forget(old)
            let persisted = try! PairingBook(senderStore.load())
            precondition(persisted.active.isEmpty && persisted.pending == [old.removalKey.bytes])
            remoteBook = Pairings(phone: false, vault: remoteStore)
            try! remoteBook!.load()
        case 18 where (try? remoteStore.load()) == nil && (try? senderStore.load()) == nil:
            print("PASS  original pairing migration, offline removal and acknowledgement")
            mac.setFallback(false)
            phone.scan(Invitation(code: desktop.code!)!)
        case 19 where mobile.live && desktop.live:
            mac.beginPairing()
        case 20 where desktop.code != nil:
            previousCode = desktop.code
            mac.cancelAdditionalPairing()
            precondition(desktop.code == nil && desktop.live)
            mac.beginPairing()
        case 21 where desktop.code != nil:
            precondition(previousCode != desktop.code && desktop.live)
            pad.scan(Invitation(code: desktop.code!)!)
        case 22 where tablet.standby && desktop.devices.last?.isPad == true:
            precondition(!tablet.available && mobile.live && desktop.live)
            precondition(desktop.devices.count == 2 && desktop.devices[0].selected && desktop.code == nil)
            precondition(desktop.devices[1].name == "iPad")
            print("PASS  first device stays selected, new QR, iPad standby without capture")
            mac.toggle()
        case 23 where mobile.peer == .muted:
            mac.select(desktop.devices[1].id)
        case 24 where mobile.standby && tablet.peer == .muted && tablet.available:
            precondition(desktop.muted && !desktop.live && !mobile.available && mic?.enabled == false)
            mac.toggle()
        case 25 where desktop.live && tablet.live && mobile.standby:
            precondition(desktop.activeDevice?.isPad == true)
            beforeSwitch = AudioInput.blocks
            mic?.onAudio(payload)
        case 26 where AudioInput.blocks == beforeSwitch + 1:
            print("PASS  manual switch preserves Mac mute and routes selected PCM")
            phone.scan(Invitation(code: second.code!)!)
        case 27 where second.live && mobile.live && desktop.live && tablet.live:
            precondition(mobile.macs[0].status == .standby && mobile.macs[1].status == .live)
            beforeSwitch = AudioInput.blocks
            mac.beginPairing()
        case 28 where desktop.code != nil:
            pairProbe(Invitation(code: desktop.code!)!)
        case 29 where probeStatus == .standby && desktop.devices.count == 3:
            precondition(desktop.activeDevice?.isPad == true && desktop.devices[2].name == "iPhone 2")
            probe?.send(.audio, Data(repeating: 21, count: 960))
            probe?.send(.muted)
            probe?.send(.live)
            // A fresh heartbeat after sending gives the receiver time to process the packets.
            probeStatus = nil
        case 30 where probeStatus == .standby:
            precondition(desktop.live && AudioInput.blocks == beforeSwitch)
            print("PASS  Mac rejects standby PCM and status changes, separate Macs can use different devices")
            mac.select(probeKey!.service)
        case 31 where probeStatus == .live && tablet.standby:
            probe?.close()
        case 32 where !desktop.connected && desktop.devices[2].connected == false:
            precondition(!desktop.live && tablet.standby && mobile.macs[0].status == .standby)
            resumeProbe()
        case 33 where probeStatus == .live && desktop.live:
            precondition(desktop.activeDevice?.id == probeKey!.service)
            print("PASS  fallback off keeps other devices quiet and allows the same source to reconnect")
            mac.setFallback(true)
            mac.toggle()
        case 34 where probeStatus == .muted:
            probe?.close()
        case 35 where desktop.activeDevice?.id == desktop.devices.first?.id && mobile.macs.first?.status == .muted:
            precondition(!desktop.live && desktop.muted && tablet.standby)
            mac.setFallback(false)
            mac.toggle()
        case 36 where desktop.live && mobile.macs.first?.status == .live:
            print("PASS  opt-in fallback chooses earliest connected device and preserves mute")
            mac.forget(desktop.devices[1].id)
        case 37 where !tablet.paired && desktop.devices.count == 2:
            precondition(desktop.live && second.live && mobile.live)
            print("PASS  forgetting one source preserves all other routes")
            resumeProbe()
        case 38 where probeStatus == .standby:
            mac.setFallback(true)
            mac.select(probeKey!.service)
        case 39 where probeStatus == .live:
            probe?.status = .muted
        case 40 where desktop.peer == .muted:
            probe?.close()
        case 41 where desktop.activeDevice?.id == desktop.devices.first?.id && desktop.muted:
            precondition(!desktop.live && second.live)
            mac.setFallback(false)
            mac.toggle()
            print("PASS  muted source cannot trigger an unmuted automatic handoff")
            exit(0)
        default:
            Transport.queue.asyncAfter(deadline: .now() + 0.05) { tick() }
            return
        }
        stage += 1
        Transport.queue.asyncAfter(deadline: .now() + 0.05) { tick() }
    }
}
