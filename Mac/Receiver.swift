import Foundation
import Network

final class Receiver {
    private let pairings = Pairings(phone: false)
    var update: (Status) -> Void = { _ in }
    var meter: (Double) -> Void = { _ in }
    private var state = Status() { didSet { if state != oldValue { update(state) } } }
    private var input = AudioInput()
    private var listener: NWListener?
    private var candidates: [ObjectIdentifier: Channel] = [:]
    private var current: Channel?
    private var check: DispatchSourceTimer?
    private var packets = 0

    func start() {
        pairings.onRemoval = { [weak self] _ in self?.listen() }
        pairings.onFailure = { [weak self] in self?.state.problem = "Couldn’t update pairing." }
        refresh()
        let timer = DispatchSource.makeTimerSource(queue: Transport.queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.refresh() }
        check = timer
        timer.resume()
        listen()
    }

    private func refresh() {
        input.discover()
        state.available = input.available
        current?.status = state.local
    }

    func listen() {
        stop()
        state.problem = nil
        do {
            try pairings.load()
            let saved = pairings.records.first?.key
            let key = saved ?? .random()
            let exchange = Exchange()
            state.paired = saved != nil
            let server = try NWListener(using: Transport.parameters(key))
            listener = server
            var service = NWListener.Service(name: key.service, type: Transport.type)
            service.noAutoRename = true
            server.service = service
            server.stateUpdateHandler = { [weak self, weak server] phase in
                guard let self, let server, self.listener === server else { return }
                switch phase {
                case .ready:
                    self.state.problem = nil
                    if saved == nil {
                        self.state.code = Invitation(key: key, publicKey: exchange.publicKey).code
                    }
                case .failed, .waiting:
                    self.state.problem = "Allow NearMic in System Settings → Privacy & Security → Local Network."
                    Transport.queue.asyncAfter(deadline: .now() + 4) { [weak self, weak server] in
                        if let server, self?.listener === server { self?.listen() }
                    }
                default: break
                }
            }
            server.newConnectionHandler = { [weak self, weak server] connection in
                guard let self, let server, self.listener === server, self.candidates.count < 6 else {
                    connection.cancel(); return
                }
                self.accept(connection, invitation: saved == nil ? key : nil, exchange: exchange)
            }
            server.start(queue: Transport.queue)
        } catch is Vault.Failure {
            state.problem = "Unlock your login keychain and try again."
        } catch {
            state.problem = "Couldn’t start the local connection."
        }
    }

    private func accept(_ connection: NWConnection, invitation: LinkKey?, exchange: Exchange) {
        let channel = Channel(connection)
        let id = ObjectIdentifier(channel)
        candidates[id] = channel
        channel.onClose = { [weak self, weak channel] in
            guard let self else { return }
            self.candidates[id] = nil
            if self.current === channel {
                self.current = nil
                self.input.write()
                self.state.connected = false
                self.state.peer = .unavailable
            }
        }
        channel.onReady = { [weak self, weak channel] in
            guard let self, let channel, invitation == nil else { return }
            self.current?.close()
            self.current = channel
            self.state.connected = true
            channel.status = self.state.local
            let name = Host.current().localizedName ?? "Mac"
            let bytes = Data(name.utf8.prefix(96))
            channel.send(.computerName, bytes + Data(count: 96 - bytes.count))
        }
        channel.onPacket = { [weak self, weak channel] packet, data in
            guard let self, let channel else { return }
            if let invitation {
                guard packet == .offer, !self.state.paired else { channel.close(); return }
                do {
                    let permanent = try exchange.derive(peer: data, invitation: invitation)
                    try self.pairings.add(permanent)
                    self.state.paired = true
                    self.state.code = nil
                    channel.send(.accepted) { [weak self] in self?.listen() }
                    // Rotate the listener even if the peer disappears before the reply.
                    channel.onClose = { [weak self] in
                        self?.candidates[id] = nil
                        if self?.state.paired == true { self?.listen() }
                    }
                } catch {
                    self.state.problem = "Pairing failed. Check Keychain access and try again."
                    channel.close()
                }
                return
            }
            guard self.current === channel else { channel.close(); return }
            switch packet {
            case .live, .muted, .unavailable:
                if packet != .live { self.input.write() }
                self.state.peer = packet
            case .audio:
                guard self.state.live else { return }
                self.input.write(data)
                if !self.input.available {
                    self.state.available = false
                    channel.status = .unavailable
                }
                self.packets += 1
                if self.packets % 5 == 0 { self.meter(level(data)) }
            default: channel.close()
            }
        }
        channel.start()
    }

    func toggle() {
        state.toggle()
        if state.muted { input.write() }
        current?.status = state.local
    }

    private func stop() {
        listener?.cancel()
        listener = nil
        state.code = nil
        for channel in Array(candidates.values) {
            if state.paired && channel !== current { channel.onClose = {} }
            channel.close()
        }
        candidates.removeAll()
    }

    func forget() {
        guard let key = pairings.records.first?.key else { return }
        do { try pairings.forget(key); listen() }
        catch { state.problem = "Couldn’t remove the saved key." }
    }
}
