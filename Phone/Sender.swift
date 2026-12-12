import Foundation
import Network

final class Sender {
    private final class Destination {
        let key: LinkKey
        var channel: Channel?
        var retry: DispatchWorkItem?
        var peer: Packet?
        init(_ key: LinkKey) { self.key = key }
    }

    private let pairings = Pairings(phone: true)
    private let kind: Packet

    init(isPad: Bool = false) {
        kind = isPad ? .tablet : .phone
    }
    private var destinations: [LinkKey: Destination] = [:]
    private var handshake: Channel?
    var update: (Status) -> Void = { _ in }
    var meter: (Double) -> Void = { _ in }
    private var state = Status() { didSet { if state != oldValue { update(state) } } }
    private var microphone: Microphone?
    private var packets = 0
    private var interrupted = false
    private var observers: [NSObjectProtocol] = []
    private var asking = false
    private var loaded = false

    func start() {
        observers = Microphone.observe { [weak self] interrupted in
            if let interrupted { self?.interrupted = interrupted }
            self?.restartAudio()
        }
        pairings.onRemoval = { [weak self] key in self?.remove(key) }
        pairings.onFailure = { [weak self] in self?.state.problem = "Couldn’t update saved Macs." }
        resume()
        update(state)
    }

    func resume() {
        if !loaded {
            do {
                try pairings.load()
                loaded = true
                state.problem = nil
            } catch { state.problem = "Unlock your iPhone to access saved Macs."; return }
        }
        for record in pairings.records {
            let destination = destinations[record.key] ?? Destination(record.key)
            destinations[record.key] = destination
            if destination.channel == nil { connect(destination) }
        }
        refresh()
    }

    private func refresh() {
        let list = pairings.records.map {
            PairedMac(id: $0.key.service, name: $0.name, status: destinations[$0.key]?.peer)
        }
        let peers = list.compactMap(\.status)
        var next = state
        next.macs = list
        next.paired = !list.isEmpty
        next.connected = !peers.isEmpty
        next.peer = peers.contains(.live) ? .live : peers.contains(.muted) ? .muted :
            peers.contains(.standby) ? .standby : .unavailable
        state = next
        if !next.peer.needsMicrophone {
            if microphone != nil { stopAudio() }
            if next.standby { state.problem = nil }
        } else if microphone == nil {
            prepareAudio()
        } else if microphone?.enabled != state.live {
            microphone?.enabled = state.live
        }
    }

    private func channel(for key: LinkKey) -> Channel {
        let endpoint = NWEndpoint.service(name: key.service, type: Transport.type, domain: "local.", interface: nil)
        return Channel(NWConnection(to: endpoint, using: Transport.parameters(key)))
    }

    func scan(_ invitation: Invitation) {
        guard loaded, handshake == nil else { return }
        state.pairing = true
        state.scanIssue = nil
        let next = channel(for: invitation.key)
        handshake = next
        let exchange = Exchange()
        next.onReady = { [weak next] in next?.send(.offer, exchange.publicKey) }
        next.onClose = { [weak self] in
            self?.handshake = nil
            self?.state.scanIssue = "Couldn’t pair. Check Local Network access and scan the current code."
            self?.state.pairing = false
        }
        next.onPacket = { [weak self, weak next] packet, _ in
            guard let self, let next else { return }
            guard packet == .accepted else { next.close(); return }
            do {
                let key = try exchange.derive(peer: invitation.publicKey, invitation: invitation.key)
                try self.pairings.add(key)
                next.onClose = {}
                next.close()
                self.handshake = nil
                self.resume()
                self.state.pairing = false
            } catch {
                next.close()
                self.state.scanIssue = "Couldn’t save pairing. Forget the phone on this Mac and retry."
            }
        }
        next.start()
    }

    func resetScanner() {
        state.scanIssue = nil
    }

    private func connect(_ destination: Destination) {
        destination.retry?.cancel()
        let next = channel(for: destination.key)
        destination.channel = next
        next.onReady = { [weak self, weak next] in
            if let self { next?.status = self.state.local }
        }
        next.onClose = { [weak self, weak destination] in
            guard let self, let destination else { return }
            destination.channel = nil
            destination.peer = nil
            self.refresh()
            let item = DispatchWorkItem { [weak self, weak destination] in
                guard let destination, destination.channel == nil else { return }
                self?.connect(destination)
            }
            destination.retry = item
            Transport.queue.asyncAfter(deadline: .now() + 0.8, execute: item)
        }
        next.onPacket = { [weak self, weak destination, weak next] packet, data in
            guard let self, let destination else { return }
            switch packet {
            case .computerName:
                if data.last == 1 && data.dropLast().contains(0) { next?.send(self.kind) }
                let name = String(decoding: data.prefix(while: { $0 != 0 }), as: UTF8.self)
                    .components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                do { try self.pairings.name(destination.key, name); self.refresh() }
                catch { self.state.problem = "Couldn’t save this Mac’s name." }
            case .live, .muted, .unavailable, .standby:
                if destination.peer != packet {
                    destination.peer = packet
                    self.refresh()
                }
            default: next?.close()
            }
        }
        next.start()
    }

    private func publishStatus() {
        for d in destinations.values where d.channel?.status != nil { d.channel?.status = state.local }
    }
    private func prepareAudio() {
        guard state.connected, state.peer.needsMicrophone, !interrupted, microphone == nil else { return }
        switch Microphone.permission {
        case .granted:
            let mic = Microphone()
            mic.onAudio = { [weak self] data in
                guard let self, self.state.live else { return }
                for d in self.destinations.values where d.peer == .live {
                    d.channel?.send(.audio, data)
                }
                self.packets += 1
                if self.packets % 5 == 0 { self.meter(level(data)) }
            }
            do {
                try mic.start()
                microphone = mic
                state.available = true
                state.problem = nil
                mic.enabled = state.live
                publishStatus()
            } catch {
                mic.stop()
                state.problem = "Microphone unavailable. End any active call and retry."
            }
        case .undetermined:
            guard !asking else { return }
            asking = true
            Microphone.requestPermission { [weak self] _ in
                Transport.queue.async { [weak self] in self?.asking = false; self?.prepareAudio() }
            }
        default:
            state.problem = "Allow microphone access in Settings."
        }
    }

    private func restartAudio() {
        guard state.peer.needsMicrophone else { return }
        stopAudio()
        if interrupted { state.problem = "Microphone interrupted" }
        else { prepareAudio() }
    }

    private func stopAudio() {
        microphone?.stop()
        microphone = nil
        state.available = false
        publishStatus()
    }

    func soundPreferenceChanged() {
        if microphone != nil { restartAudio() }
    }

    func setMuted(_ value: Bool) {
        guard state.connected, state.available, state.muted != value else { return }
        toggle()
    }

    func toggle() {
        state.toggle()
        microphone?.feedback(muted: state.muted)
        microphone?.enabled = state.live
        publishStatus()
    }

    func forget(_ id: String) {
        guard let key = destinations.keys.first(where: { $0.service == id }) else { return }
        do { try pairings.forget(key); remove(key) }
        catch { state.problem = "Couldn’t remove the saved Mac." }
    }

    private func remove(_ key: LinkKey) {
        let d = destinations.removeValue(forKey: key)
        d?.retry?.cancel()
        d?.channel?.onClose = {}
        d?.channel?.close()
        refresh()
    }
}
