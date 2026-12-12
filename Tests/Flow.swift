import Foundation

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
    func stop() { Self.current = nil }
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
            phone.update = { mobile = $0 }
            mac.update = { desktop = $0 }
            mini.update = { second = $0 }
            mini.start()
            phone.start()
            mac.start()
            tick()
        }
        q.asyncAfter(deadline: .now() + 45) {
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
            mini.forget()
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
            exit(0)
        default:
            Transport.queue.asyncAfter(deadline: .now() + 0.05) { tick() }
            return
        }
        stage += 1
        Transport.queue.asyncAfter(deadline: .now() + 0.05) { tick() }
    }
}
