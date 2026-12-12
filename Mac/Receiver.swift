import Foundation
import Network

// One TLS listener per pairing. All callbacks and routing decisions run on Transport.queue.
final class Receiver {
    private final class Endpoint {
        let key: LinkKey
        let exchange: Exchange?
        var server: NWListener?
        var candidates: [ObjectIdentifier: Channel] = [:]
        var channel: Channel?
        var peer: Packet = .unavailable
        var kind: Packet?

        init(_ key: LinkKey, exchange: Exchange? = nil) {
            self.key = key
            self.exchange = exchange
        }

        func close() {
            server?.cancel()
            server = nil
            channel = nil
            for c in Array(candidates.values) { c.close() }
            candidates.removeAll()
        }
    }

    private let pairings = Pairings(phone: false)
    var update: (Status) -> Void = { _ in }
    var meter: (Double) -> Void = { _ in }
    private var state = Status() { didSet { if state != oldValue { update(state) } } }
    private var input = AudioInput()
    private var sources: [LinkKey: Endpoint] = [:]
    private var invitation: Endpoint?
    private var online: [LinkKey] = []
    private var selected: LinkKey?
    // While other devices are standing by, only the dropped source can resume automatically.
    private var waitingFor: LinkKey?
    private var check: DispatchSourceTimer?
    private var packets = 0

    func start() {
        pairings.onRemoval = { [weak self] key in self?.remove(key) }
        pairings.onFailure = { [weak self] in self?.state.problem = "Couldn’t update pairing." }
        let timer = DispatchSource.makeTimerSource(queue: Transport.queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.refresh() }
        check = timer
        timer.resume()
        listen()
    }

    func listen() {
        cancelPairing()
        selected = nil
        online.removeAll()
        waitingFor = nil
        input.write()
        for source in sources.values { source.close() }
        sources.removeAll()
        state.problem = nil
        do {
            try pairings.load()
            for record in pairings.records { add(record.key) }
            refresh()
            if sources.isEmpty { beginPairing() }
        } catch {
            state.problem = "Unlock your login keychain and try again."
        }
    }

    private func add(_ key: LinkKey) {
        let source = Endpoint(key)
        sources[key] = source
        advertise(source)
    }

    func beginPairing() {
        guard invitation == nil else { return }
        let endpoint = Endpoint(.random(), exchange: Exchange())
        invitation = endpoint
        state.pairing = true
        advertise(endpoint)
    }

    func cancelAdditionalPairing() {
        if !sources.isEmpty { cancelPairing() }
    }

    private func cancelPairing() {
        invitation?.close()
        invitation = nil
        state.code = nil
        state.pairing = false
    }

    private func advertise(_ endpoint: Endpoint) {
        do {
            let server = try NWListener(using: Transport.parameters(endpoint.key))
            endpoint.server = server
            var service = NWListener.Service(name: endpoint.key.service, type: Transport.type)
            service.noAutoRename = true
            server.service = service
            server.stateUpdateHandler = { [weak self, weak server, weak endpoint] phase in
                guard let self, let endpoint, let server, endpoint.server === server else { return }
                switch phase {
                case .ready:
                    if let exchange = endpoint.exchange, self.invitation === endpoint {
                        self.state.code = Invitation(key: endpoint.key, publicKey: exchange.publicKey).code
                    }
                    self.state.problem = nil
                case .failed, .waiting:
                    server.cancel()
                    endpoint.server = nil
                    self.retry(endpoint)
                default: break
                }
            }
            server.newConnectionHandler = { [weak self, weak endpoint, weak server] connection in
                guard let self, let endpoint, let server, endpoint.server === server,
                      endpoint.candidates.count < 6 else { connection.cancel(); return }
                self.accept(connection, on: endpoint)
            }
            server.start(queue: Transport.queue)
        } catch { retry(endpoint) }
    }

    private func retry(_ endpoint: Endpoint) {
        if endpoint === invitation { state.code = nil }
        if online.isEmpty { state.problem = "Allow NearMic in System Settings → Privacy & Security → Local Network." }
        Transport.queue.asyncAfter(deadline: .now() + 4) { [weak self, weak endpoint] in
            guard let self, let endpoint, self.invitation === endpoint || self.sources[endpoint.key] === endpoint else { return }
            self.advertise(endpoint)
        }
    }

    private func accept(_ connection: NWConnection, on endpoint: Endpoint) {
        let channel = Channel(connection)
        let id = ObjectIdentifier(channel)
        endpoint.candidates[id] = channel
        channel.onClose = { [weak self, weak endpoint, weak channel] in
            guard let self, let endpoint, let channel else { return }
            endpoint.candidates[id] = nil
            guard endpoint.channel === channel else { return }
            endpoint.channel = nil
            self.disconnected(endpoint.key)
        }
        channel.onReady = { [weak self, weak endpoint, weak channel] in
            guard let self, let endpoint, let channel, endpoint.exchange == nil else { return }
            let previous = endpoint.channel
            endpoint.channel = channel
            previous?.close()
            endpoint.peer = .unavailable
            endpoint.kind = nil
            if !self.online.contains(endpoint.key) { self.online.append(endpoint.key) }
            if previous != nil && self.selected == endpoint.key { self.input.write() }
            if self.selected == nil && (self.waitingFor == nil || self.waitingFor == endpoint.key) {
                self.selected = endpoint.key
                self.waitingFor = nil
            }
            channel.send(.computerName, Packet.computerInfo(Host.current().localizedName ?? "Mac"))
            self.refresh()
        }
        channel.onPacket = { [weak self, weak endpoint, weak channel] packet, data in
            guard let self, let channel, let endpoint else { return }
            if let exchange = endpoint.exchange {
                guard packet == .offer, self.invitation === endpoint else { channel.close(); return }
                do {
                    let permanent = try exchange.derive(peer: data, invitation: endpoint.key)
                    try self.pairings.add(permanent)
                    // Consume before acknowledging so no concurrent offer can reuse the QR.
                    self.invitation = nil
                    endpoint.server?.cancel()
                    endpoint.server = nil
                    self.state.code = nil
                    self.state.pairing = false
                    self.add(permanent)
                    self.refresh()
                    for other in Array(endpoint.candidates.values) where other !== channel { other.close() }
                    // Keep the accepted channel alive until the send completes or times out.
                    channel.onClose = { endpoint.candidates[id] = nil }
                    channel.send(.accepted) { [weak channel] in channel?.close() }
                } catch {
                    self.state.problem = "Couldn’t save pairing. Check Keychain access and try again."
                    channel.close()
                }
                return
            }
            guard endpoint.channel === channel else { channel.close(); return }
            self.receive(packet, data, from: endpoint)
        }
        channel.start()
    }

    private func receive(_ packet: Packet, _ data: Data, from source: Endpoint) {
        switch packet {
        case .phone, .tablet:
            guard source.kind == nil else { return }
            source.kind = packet
            if packet == .tablet {
                do { try pairings.identifyTablet(source.key) }
                catch { state.problem = "Couldn’t save the device type." }
            }
            refresh()
        case .live, .muted, .unavailable:
            guard source.peer != packet else { return }
            source.peer = packet
            if selected == source.key && packet != .live { input.write() }
            refresh()
        case .audio:
            guard selected == source.key, state.live else { return }
            input.write(data)
            if !input.available { refresh(); return }
            packets += 1
            if packets % 5 == 0 { meter(level(data)) }
        default: source.channel?.close()
        }
    }

    private func refresh() {
        input.discover()
        var next = state
        next.available = input.available
        next.paired = !sources.isEmpty
        next.connected = selected != nil
        next.peer = selected.flatMap { sources[$0]?.peer } ?? .unavailable
        next.devices = pairings.records.map { record in
            let key = record.key
            let connected = sources[key]?.channel != nil
            return PairedDevice(id: key.service, name: record.name == "Mac" ? "iPhone" : record.name,
                                isPad: record.isPad == true, connected: connected, selected: selected == key)
        }
        state = next
        for (key, source) in sources {
            source.channel?.status = key == selected ? state.local : (source.kind == nil ? .unavailable : .standby)
        }
    }

    private func disconnected(_ key: LinkKey) {
        online.removeAll { $0 == key }
        if selected == key {
            // A phone-side mute must not turn into a hot mic on automatic handoff.
            if state.fallback && !online.isEmpty && state.peer == .muted && !state.muted { state.toggle() }
            input.write()
            selected = state.fallback ? online.first : nil
            waitingFor = selected == nil ? key : nil
        }
        if online.isEmpty { waitingFor = nil }
        refresh()
    }

    func select(_ id: String) {
        guard let key = online.first(where: { $0.service == id }), selected != key else { return }
        input.write()
        selected = key
        waitingFor = nil
        refresh()
    }

    func setFallback(_ enabled: Bool) {
        state.fallback = enabled
        UserDefaults.standard.set(enabled, forKey: "automaticFallback")
        if enabled, selected == nil, let first = online.first { select(first.service) }
    }

    func toggle() {
        state.toggle()
        if state.muted { input.write() }
        refresh()
    }

    func forget(_ id: String) {
        guard let key = sources.keys.first(where: { $0.service == id }) else { return }
        do { try pairings.forget(key); remove(key) }
        catch { state.problem = "Couldn’t remove the saved key." }
    }

    private func remove(_ key: LinkKey) {
        sources.removeValue(forKey: key)?.close()
        disconnected(key)
        if sources.isEmpty { beginPairing() }
    }
}
