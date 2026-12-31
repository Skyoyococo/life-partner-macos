import BuddyCore
import Foundation
@preconcurrency import Network
import Security

/// One selected local IPv4 interface, one room and one guest. The connection
/// must have negotiated the invite's TLS PSK before any action is delivered.
/// This type never accesses the phone server, pasteboard or application data.
@MainActor final class VisitLink {
    static let type = "_lpvisit._tcp"
    static let roomPrefix = "Qing-"
    private static let suite: UInt16 = 0x00A8  // TLS_PSK_WITH_AES_128_GCM_SHA256
    private let address: String
    private let device: BuddyCore.IPv4Address?
    private var server: NWListener?
    private var browser: NWBrowser?
    private var endpoints: [String: NWEndpoint] = [:]
    private var connection: NWConnection?
    private var timeout: Task<Void, Never>?
    private var reserved = false
    private var closed = false
    private var recent = [TimeInterval]()
    private var pending = 0
    var ready: (NWEndpoint.Port) -> Void = { _ in }
    var found: ([String]) -> Void = { _ in }
    var secured: () -> Void = {}
    var incoming: (Data) -> Void = { _ in }
    var failure: (String) -> Void = { _ in }
    init?(_ choice: BuddyCore.IPv4Address) {
        guard choice.privateLAN, choice.mask != 0, choice.name.hasPrefix("en"),
            BuddyCore.IPv4Address.current().contains(choice)
        else { return nil }
        device = choice
        address = choice.address
    }
    #if DEBUG
        init(loopback: Void) {
            device = nil
            address = "127.0.0.1"
        }
        func testJoin(_ port: NWEndpoint.Port, passphrase: String) throws {
            guard device == nil else { return }
            try join(.hostPort(host: "127.0.0.1", port: port), passphrase)
        }
    #endif
    private func parameters(_ passphrase: String) throws -> NWParameters {
        guard let pass = VisitInvite.normalize(passphrase),
            let suite = tls_ciphersuite_t(rawValue: Self.suite)
        else { throw CocoaError(.coderInvalidValue) }
        let tls = NWProtocolTLS.Options()
        let opt = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(opt, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(opt, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(opt, suite)
        let secret = Data(pass.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        let name = Data("lp-visit-v1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(opt, secret as __DispatchData, name as __DispatchData)
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 12
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 45
        tcp.keepaliveInterval = 15
        tcp.keepaliveCount = 3
        let p = NWParameters(tls: tls, tcp: tcp)
        p.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(address), port: .any)
        p.includePeerToPeer = false
        p.allowLocalEndpointReuse = false
        (p.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        return p
    }
    private func sameNetwork(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint, case .ipv4(let value) = host else { return false }
        let ip = String(describing: value).split(separator: "%").first.map(String.init) ?? ""
        if let device {
            return device.contains(ip) && ip != address && BuddyCore.IPv4Address.current().contains(device)
        }
        return ip == "127.0.0.1"
    }
    func host(_ room: String, passphrase: String) throws {
        guard !reserved, !closed, server == nil, Self.validRoom(room) else { throw CocoaError(.coderInvalidValue) }
        let service = try NWListener(using: parameters(passphrase))
        server = service
        if device != nil { service.service = NWListener.Service(name: room, type: Self.type, domain: "local.") }
        service.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, !closed, !reserved, let server else { return }
                switch state {
                case .ready: if let port = server.port { ready(port) }
                case .failed, .cancelled: fail("无法建立邀请，请检查本地网络权限和网络连接。")
                default: break
                }
            }
        }
        service.newConnectionHandler = { [weak self] c in
            Task { @MainActor [weak self] in
                guard let self, !closed, !reserved, sameNetwork(c.endpoint) else {
                    c.cancel()
                    return
                }
                bind(c)
            }
        }
        service.start(queue: .main)
    }
    static func validRoom(_ name: String) -> Bool {
        name.hasPrefix(roomPrefix) && name.utf8.count == roomPrefix.utf8.count + 6
            && name.suffix(6).utf8.allSatisfy { (48...57).contains($0) }
    }
    func discover() {
        guard let device, browser == nil, !closed, !reserved else { return }
        let options = NWParameters.tcp
        options.includePeerToPeer = false
        let lookup = NWBrowser(for: .bonjour(type: Self.type, domain: "local."), using: options)
        browser = lookup
        lookup.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, !closed, !reserved else { return }
                switch state {
                case .failed, .waiting: fail("暂时无法发现同伴。请检查本地网络权限。")
                default: break
                }
            }
        }
        lookup.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor [weak self] in
                guard let self, !closed, !reserved else { return }
                endpoints.removeAll()
                for row in results.prefix(64) {
                    guard case .service(let name, _, _, let iface) = row.endpoint, Self.validRoom(name),
                        iface?.name == device.name || row.interfaces.contains(where: { $0.name == device.name })
                    else { continue }
                    endpoints[name] = row.endpoint
                }
                found(endpoints.keys.sorted())
            }
        }
        lookup.start(queue: .main)
    }
    func connect(room: String, passphrase: String) throws {
        guard let service = endpoints[room], device != nil else { throw CocoaError(.fileNoSuchFile) }
        try join(service, passphrase)
    }
    private func join(_ endpoint: NWEndpoint, _ secret: String) throws {
        guard !closed, !reserved else { throw CocoaError(.coderInvalidValue) }
        let c = try NWConnection(to: endpoint, using: parameters(secret))
        bind(c)
    }
    private func bind(_ c: NWConnection) {
        reserved = true
        connection = c
        server?.cancel()
        server = nil
        browser?.cancel()
        browser = nil
        endpoints.removeAll()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(16)) } catch { return }
            self?.fail("连接超时，邀请已结束。")
        }
        c.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, !closed, let connection else { return }
                switch state {
                case .ready:
                    guard let path = connection.currentPath?.remoteEndpoint, sameNetwork(path),
                        let metadata = connection.metadata(definition: NWProtocolTLS.definition)
                            as? NWProtocolTLS.Metadata,
                        sec_protocol_metadata_get_negotiated_tls_ciphersuite(metadata.securityProtocolMetadata)
                            .rawValue == Self.suite
                    else {
                        fail("无法确认本地加密连接，已结束。")
                        return
                    }
                    timeout?.cancel()
                    timeout = nil
                    secured()
                    receive()
                case .failed, .cancelled: fail("连接已断开，请核对一次性邀请码和网络。")
                default: break
                }
            }
        }
        c.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self, !closed, timeout == nil else { return }
                if path.status != .satisfied || path.remoteEndpoint.map({ !sameNetwork($0) }) != false {
                    fail("网络已变化，已结束串门。")
                }
            }
        }
        c.start(queue: .main)
    }
    private func receive() {
        guard !closed, let connection else { return }
        connection.receive(minimumIncompleteLength: 3, maximumLength: 3) { [weak self] bytes, _, end, error in
            Task { @MainActor [weak self] in
                guard let self, !closed else { return }
                let now = ProcessInfo.processInfo.systemUptime
                recent.removeAll { now - $0 >= 10 }
                guard error == nil, let bytes, bytes.count == 3, recent.count < 15 else {
                    fail("对方离开或消息不可用，串门已结束。")
                    return
                }
                recent.append(now)
                incoming(bytes)
                if end { fail("对方已离开。") } else { receive() }
            }
        }
    }
    func send(_ data: Data) {
        guard !closed, let connection, data.count == 3, pending < 8 else {
            fail("无法发送，已断开。")
            return
        }
        pending += 1
        connection.send(
            content: data,
            completion: .contentProcessed { [weak self] error in
                Task { @MainActor [weak self] in
                    guard let self, !closed else { return }
                    pending -= 1
                    if error != nil { fail("连接已断开。") }
                }
            })
    }
    private func fail(_ message: String) {
        guard !closed else { return }
        let notify = failure
        stop()
        notify(message)
    }
    func stop() {
        closed = true
        timeout?.cancel()
        timeout = nil
        server?.cancel()
        server = nil
        connection?.cancel()
        connection = nil
        browser?.cancel()
        browser = nil
        endpoints.removeAll()
        recent.removeAll()
        incoming = { _ in }
        ready = { _ in }
        secured = {}
        found = { _ in }
        failure = { _ in }
    }
}

#if DEBUG
    extension VisitLink {
        static func exerciseLoopback() async {
            await exercisePair(matching: false)
            await exercisePair(matching: true)
        }
        private static func exercisePair(matching: Bool) async {
            let local = VisitLink(loopback: ())
            let guest = VisitLink(loopback: ())
            defer {
                local.stop()
                guest.stop()
            }
            let code = VisitInvite.make()
            var seen: [Data] = []
            var failure = ""
            local.failure = { failure = "owner " + $0 }
            guest.failure = { failure = "guest " + $0 }
            local.ready = { port in
                do { try guest.testJoin(port, passphrase: matching ? code : VisitInvite.make()) } catch {
                    failure = error.localizedDescription
                }
            }
            local.secured = { local.send(Data([0x51, 1, 1])) }
            guest.secured = { guest.send(Data([0x51, 1, 1])) }
            local.incoming = { seen.append($0) }
            guest.incoming = { seen.append($0) }
            try! local.host("Qing-100001", passphrase: code)
            for _ in 0..<380 where failure.isEmpty && seen.count < 2 {
                try? await Task.sleep(for: .milliseconds(50))
            }
            if !matching {
                precondition(!failure.isEmpty && seen.isEmpty)
                print("PASS mismatched visit invitations refused locally")
                return
            }
            precondition(
                failure.isEmpty && seen == [Data([0x51, 1, 1]), Data([0x51, 1, 1])],
                "Loopback pairing failed: " + failure)
            print("PASS two encrypted loopback endpoints, no discovery or network advertisement")
        }
    }
#endif
