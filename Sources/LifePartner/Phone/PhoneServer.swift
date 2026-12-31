import BuddyCore
import Foundation
@preconcurrency import Network

@MainActor final class PhoneServer {
    private let listener: NWListener
    private let address: String
    private let accepts: (String) -> Bool
    private var peers = [ObjectIdentifier: PhoneClient]()
    private var recent = [Double]()
    private(set) var authority = ""
    var ready: (String) -> Void = { _ in }
    var failed: () -> Void = {}
    var large: (String) -> Bool = { _ in false }
    var post: (String, Data) async -> Data? = { _, _ in nil }
    private var stopping = false
    private var timeout: Task<Void, Never>?

    convenience init(local: BuddyCore.IPv4Address) throws {
        guard local.privateLAN, local.mask != 0, local.name.hasPrefix("en") || local.name.hasPrefix("bridge")
        else { throw CocoaError(.fileNoSuchFile) }
        try self.init(address: local.address, accepts: local.contains)
    }
    #if DEBUG
        static func testing() throws -> PhoneServer {
            try PhoneServer(address: "127.0.0.1", accepts: { $0 == "127.0.0.1" })
        }
    #endif
    private init(address: String, accepts: @escaping (String) -> Bool) throws {
        self.address = address
        self.accepts = accepts
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(address), port: .any)
        p.includePeerToPeer = false
        p.allowLocalEndpointReuse = false
        listener = try NWListener(using: p)
    }
    func start() {
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, !stopping else { return }
                switch state {
                case .ready:
                    timeout?.cancel()
                    guard let port = listener.port else {
                        failed()
                        return
                    }
                    authority = address + ":" + String(port.rawValue)
                    ready(authority)
                case .failed, .cancelled: failed()
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] c in
            Task { @MainActor [weak self] in
                guard let self, !stopping else {
                    c.cancel()
                    return
                }
                admit(c)
            }
        }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(14)) } catch { return }
            if let self, authority.isEmpty, !stopping { failed() }
        }
        listener.start(queue: .main)
    }
    private func admit(_ c: NWConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        recent.removeAll { now - $0 >= 1 }
        guard !stopping, !authority.isEmpty, peers.count < 8, recent.count < 64,
            case .hostPort(let host, _) = c.endpoint,
            case .ipv4(let remote) = host
        else {
            c.cancel()
            return
        }
        let ip = String(describing: remote).components(separatedBy: "%")[0]
        guard accepts(ip) else {
            c.cancel()
            return
        }
        recent.append(now)
        let client = PhoneClient(self, connection: c, address: ip)
        peers[ObjectIdentifier(c)] = client
        client.start()
    }
    fileprivate func remove(_ c: NWConnection) { peers[ObjectIdentifier(c)] = nil }
    func stop() {
        stopping = true
        timeout?.cancel()
        listener.newConnectionHandler = nil
        listener.stateUpdateHandler = nil
        listener.cancel()
        for peer in Array(peers.values) { peer.close() }
        peers.removeAll()
    }
    static func readAsset(_ path: String) -> Data? {
        guard PhoneHTTP.routes.contains(path) else { return nil }
        let name = path == "/" ? "index.html" : String(path.dropFirst())
        #if DEBUG
            let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Phone")
        #else
            guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Phone") else { return nil }
        #endif
        return try? Data(contentsOf: folder.appendingPathComponent(name))
    }
}

@MainActor private final class PhoneClient {
    private weak var server: PhoneServer?
    private let connection: NWConnection
    private let address: String
    private var parser = PhoneHTTP()
    private var deadline: Task<Void, Never>?
    private var serving: Task<Void, Never>?
    private var closed = false
    init(_ server: PhoneServer, connection: NWConnection, address: String) {
        self.server = server
        self.connection = connection
        self.address = address
    }
    func start() {
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(18)) } catch { return }
            self?.close()
        }
        connection.start(queue: .main)
        read()
    }
    func close() {
        if closed { return }
        closed = true
        deadline?.cancel()
        serving?.cancel()
        connection.cancel()
        server?.remove(connection)
    }
    func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
            [weak self] bytes, _, done, error in
            Task { @MainActor [weak self] in
                guard let self, !closed else { return }
                guard let server, error == nil, let bytes, !bytes.isEmpty else {
                    close()
                    return
                }
                switch parser.receive(bytes, authority: server.authority, large: server.large(address)) {
                case .more: if done { close() } else { read() }
                case .invalid:
                    send(nil)
                case .get(let file):
                    let mime =
                        file == "/"
                        ? "text/html; charset=utf-8"
                        : file.hasSuffix(".css") ? "text/css; charset=utf-8" : "text/javascript; charset=utf-8"
                    send(PhoneServer.readAsset(file), mime: mime)
                case .post(let data):
                    parser = PhoneHTTP()
                    serving = Task { [weak self, weak server] in
                        guard let self, !closed else { return }
                        let result = await server?.post(address, data)
                        if !closed { send(result) }
                    }
                }
            }
        }
    }
    private func send(_ data: Data?, mime: String = "application/octet-stream") {
        let lines = [
            data == nil ? "HTTP/1.1 403 Forbidden" : "HTTP/1.1 200 OK",
            "Content-Length: \(data?.count ?? 0)", "Content-Type: " + mime,
            "Cache-Control: no-store", "Connection: close", "X-Content-Type-Options: nosniff",
            "Cross-Origin-Resource-Policy: same-origin", "Referrer-Policy: no-referrer", "X-Frame-Options: DENY",
            "Permissions-Policy: camera=(), microphone=(), geolocation=()",
            "Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
        ]
        var response = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if let data { response.append(data) }
        connection.send(
            content: response, contentContext: .finalMessage, isComplete: true,
            completion: .contentProcessed { [weak self] _ in
                Task { @MainActor [weak self] in self?.close() }
            })
    }
}
