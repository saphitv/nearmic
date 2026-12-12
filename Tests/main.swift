import Foundation
import Network

let mac = Exchange()
let invitation = Invitation(key: .random(), publicKey: mac.publicKey)
let scan = Invitation(code: invitation.code)!
let phone = Exchange()
let key = try phone.derive(peer: scan.publicKey, invitation: scan.key)
let serverKey = try mac.derive(peer: phone.publicKey, invitation: invitation.key)
precondition(key == serverKey && key != invitation.key)
precondition(Invitation(code: "nearmic:1:bad") == nil)
precondition(Invitation(code: invitation.code + "?") == nil)
print("PASS  QR validation and independent key agreement")

let q = Transport.queue
let listener = try NWListener(using: Transport.parameters(serverKey))
var client: Channel?
var server: Channel?
var received = 0
var count = 0
let samples = Data((0..<960).map { UInt8(truncatingIfNeeded: $0) })

func run(_ attempt: Int) {
    let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: listener.port!)
    let params = Transport.parameters(attempt == 0 ? invitation.key : key)
    let channel = Channel(NWConnection(to: endpoint, using: params))
    client = channel
    channel.onReady = { [weak channel] in
        precondition(attempt > 0, "retired QR authenticated")
        channel?.status = .live
        channel?.send(.audio, samples)
        channel?.send(.muted)
    }
    channel.onClose = {
        if attempt == 0 {
            print("PASS  retired QR key rejected by TLS")
            run(1)
        } else if attempt == 1 {
            run(2)
        } else {
            precondition(received == 2 && count == 2)
            print("PASS  encrypted audio, exact framing, mute and second connection")
            exit(0)
        }
    }
    channel.start()
}

listener.newConnectionHandler = { connection in
    let channel = Channel(connection)
    server = channel
    channel.onReady = { [weak channel] in channel?.status = .live }
    channel.onPacket = { [weak channel] packet, data in
        switch packet {
        case .audio:
            precondition(data == samples)
            received += 1
        case .muted:
            count += 1
            channel?.close()
        case .live: break
        default: fatalError("unexpected packet")
        }
    }
    channel.start()
}
listener.stateUpdateHandler = { state in
    if case .ready = state { run(0) }
}
listener.start(queue: q)
q.asyncAfter(deadline: .now() + 12) { fatalError("transport timeout") }
dispatchMain()
