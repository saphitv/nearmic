import Foundation
import Network

struct PairedMac: Identifiable, Equatable {
    let id: String
    let name: String
    let status: Packet?
}

// Serialized on Transport.queue. Store all changes to active and pending
// keys in one Keychain update so a crash cannot restore a forgotten Mac.
struct PairingBook: Codable {
    struct Record: Codable {
        var bytes: Data
        var name: String
        var isPad: Bool?
        var key: LinkKey { LinkKey(bytes)! }
    }
    var active: [Record] = []
    var pending: [Data] = []

    init() {}

    init(_ data: Data?) throws {
        guard let data else { return }
        if let old = LinkKey(data) {
            active = [Record(bytes: old.bytes, name: "Mac")]
        } else {
            self = try JSONDecoder().decode(Self.self, from: data)
            guard active.allSatisfy({ $0.bytes.count == 32 }), pending.allSatisfy({ $0.count == 32 }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
    }
}

final class Pairings {
    private let vault: Vault
    private var book = PairingBook()
    var records: [PairingBook.Record] { book.active }
    var onRemoval: (LinkKey) -> Void = { _ in }
    var onFailure: () -> Void = {}
    private let side: String
    private var remote: String { side == "p" ? "m" : "p" }
    private let type = "_nearmic-r._tcp"
    private var browser: NWBrowser?
    private var notices: [LinkKey: NWListener] = [:]
    private var outgoing: [LinkKey: Channel] = [:]
    private var incoming: [ObjectIdentifier: Channel] = [:]
    private var retry: DispatchWorkItem?

    init(phone: Bool, vault: Vault = Vault()) {
        self.vault = vault
        side = phone ? "p" : "m"
    }

    func load() throws {
        book = try PairingBook(vault.load())
        sync()
    }

    private func commit(_ next: PairingBook) throws {
        if next.active.isEmpty && next.pending.isEmpty { try vault.clear() }
        else { try vault.save(JSONEncoder().encode(next)) }
        book = next
    }

    func add(_ key: LinkKey) throws {
        var next = book
        next.active.append(.init(bytes: key.bytes, name: side == "p" ? "Mac" : deviceName("iPhone")))
        try commit(next)
        sync()
    }

    private func deviceName(_ base: String) -> String {
        let names = Set(records.map { $0.name == "Mac" ? "iPhone" : $0.name })
        var candidate = base
        var i = 1
        while names.contains(candidate) {
            i += 1
            candidate = "\(base) \(i)"
        }
        return candidate
    }

    func identifyTablet(_ key: LinkKey) throws {
        guard let i = records.firstIndex(where: { $0.key == key }), records[i].isPad != true else { return }
        var next = book
        next.active[i].isPad = true
        next.active[i].name = deviceName("iPad")
        try commit(next)
    }

    func name(_ key: LinkKey, _ value: String) throws {
        guard let i = records.firstIndex(where: { $0.key == key }), records[i].name != value else { return }
        var next = book
        next.active[i].name = value
        try commit(next)
    }

    func forget(_ key: LinkKey) throws {
        guard records.contains(where: { $0.key == key }) else { return }
        var next = book
        next.active.removeAll { $0.key == key }
        next.pending.append(key.removalKey.bytes)
        try commit(next)
        sync()
    }

    // A separate TLS service lets forget work even if the other device is
    // offline. Only a deletion-specific key survives until acknowledgement.
    private func sync() {
        let pending = Set(book.pending.compactMap(LinkKey.init))
        for (key, listener) in notices where !pending.contains(key) {
            notices[key] = nil
            listener.cancel()
        }
        for key in pending where notices[key] == nil { advertise(key) }
        if book.active.isEmpty && pending.isEmpty {
            browser?.cancel()
            browser = nil
            return
        }
        if browser == nil {
            let params = NWParameters.tcp
            params.includePeerToPeer = true
            let b = NWBrowser(for: .bonjour(type: type, domain: nil), using: params)
            browser = b
            b.browseResultsChangedHandler = { [weak self, weak b] _, _ in
                if let self, let b, self.browser === b { self.match() }
            }
            b.stateUpdateHandler = { [weak self, weak b] state in
                guard let self, let b, self.browser === b, case .failed = state else { return }
                self.browser = nil
                self.retryLater()
            }
            b.start(queue: Transport.queue)
        }
        match()
    }

    private func retryLater() {
        guard retry == nil else { return }
        let task = DispatchWorkItem { [weak self] in self?.retry = nil; self?.sync() }
        retry = task
        Transport.queue.asyncAfter(deadline: .now() + 3, execute: task)
    }

    private func advertise(_ key: LinkKey) {
        do {
            let listener = try NWListener(using: Transport.parameters(key))
            notices[key] = listener
            listener.service = NWListener.Service(name: side + key.service, type: type)
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener, self.notices[key] === listener, case .failed = state else { return }
                self.notices[key] = nil
                self.retryLater()
            }
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                guard let self, let listener, self.notices[key] === listener, self.incoming.count < 8
                else { connection.cancel(); return }
                let c = Channel(connection)
                let id = ObjectIdentifier(c)
                self.incoming[id] = c
                c.onClose = { [weak self] in self?.incoming[id] = nil }
                c.onReady = { [weak c] in c?.send(.forget) }
                c.onPacket = { [weak self, weak c] packet, _ in
                    defer { c?.close() }
                    guard let self, packet == .forgotten else { return }
                    do { try self.acknowledge(key) } catch { self.onFailure() }
                }
                c.start()
            }
            listener.start(queue: Transport.queue)
        } catch { retryLater() }
    }

    private func acknowledge(_ key: LinkKey) throws {
        var next = book
        next.pending.removeAll { $0 == key.bytes }
        try commit(next)
        sync()
    }

    private func match() {
        guard let browser else { return }
        let keys = records.map { $0.key.removalKey } + book.pending.compactMap(LinkKey.init)
        for item in browser.browseResults {
            guard case let .service(name, _, _, _) = item.endpoint,
                  let key = keys.first(where: { remote + $0.service == name }),
                  outgoing[key] == nil else { continue }
            let c = Channel(NWConnection(to: item.endpoint, using: Transport.parameters(key)))
            outgoing[key] = c
            c.onClose = { [weak self] in self?.outgoing[key] = nil; self?.retryLater() }
            c.onPacket = { [weak self, weak c] packet, _ in
                guard let self, let c, packet == .forget else { c?.close(); return }
                do {
                    if let old = self.records.first(where: { $0.key.removalKey == key }) {
                        var next = self.book
                        next.active.removeAll { $0.key == old.key }
                        try self.commit(next)
                        self.onRemoval(old.key)
                        self.sync()
                    } else if self.book.pending.contains(key.bytes) {
                        try self.acknowledge(key)
                    }
                    c.send(.forgotten) { [weak c] in c?.close() }
                } catch { self.onFailure(); c.close() }
            }
            c.start()
        }
    }
}
