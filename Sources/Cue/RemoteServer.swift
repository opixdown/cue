import Foundation
import Network

/// A tiny HTTP server on the local network. It serves the helper page, streams the prompter's
/// state with server-sent events, and accepts commands. Every API call must carry the session code.
final class RemoteServer: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var code = RemoteServer.makeCode()
    @Published private(set) var port: UInt16 = 0
    @Published private(set) var error: String?
    @Published private(set) var clients = 0

    /// Called on the main queue with a decoded JSON command.
    var onCommand: (([String: Any]) -> Void)?
    var stateProvider: (() -> [String: Any])?
    var scriptProvider: (() -> String)?

    private var listener: NWListener?
    private var streams: [ObjectIdentifier: NWConnection] = [:]
    private var pingTimer: Timer?
    private static let preferredPort: UInt16 = 7337

    var link: String? {
        guard isRunning, port != 0 else { return nil }
        let host = RemoteServer.localIPv4().first ?? ProcessInfo.processInfo.hostName
        return "http://\(host):\(port)/?code=\(code)"
    }

    func start() {
        guard !isRunning else { return }
        error = nil
        listen(on: RemoteServer.preferredPort)
    }

    func stop() {
        pingTimer?.invalidate()
        pingTimer = nil
        for c in streams.values { c.cancel() }
        streams.removeAll()
        listener?.cancel()
        listener = nil
        isRunning = false
        port = 0
        updateClients()
    }

    /// Drops everyone connected with the old code.
    func newCode() {
        code = RemoteServer.makeCode()
        for c in streams.values { c.cancel() }
        streams.removeAll()
        updateClients()
    }

    func broadcastState() {
        guard !streams.isEmpty, let state = stateProvider?() else { return }
        broadcast(event: "state", payload: state)
    }

    func broadcastScript() {
        guard !streams.isEmpty, let script = scriptProvider?() else { return }
        broadcast(event: "script", payload: ["text": script])
    }

    // MARK: Listening

    private func listen(on port: UInt16) {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let l: NWListener
        do {
            l = port == 0 ? try NWListener(using: params) : try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
        } catch {
            self.error = "Couldn't start sharing: \(error.localizedDescription)"
            return
        }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.stateUpdateHandler = { [weak self, weak l] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.port = l?.port?.rawValue ?? 0
                self.isRunning = true
                self.startPings()
                if let link = self.link { print("Cue helper link: \(link)"); fflush(stdout) }
            case .failed:
                l?.cancel()
                if port != 0 {
                    self.listen(on: 0)   // preferred port busy: take any free one
                } else {
                    self.error = "Couldn't open a network port for sharing."
                    self.isRunning = false
                }
            default:
                break
            }
        }
        listener = l
        l.start(queue: .main)
    }

    private func startPings() {
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            guard let self else { return }
            for c in self.streams.values { self.write(Data(": ping\n\n".utf8), to: c) }
        }
    }

    // MARK: HTTP

    private func accept(_ c: NWConnection) {
        c.start(queue: .main)
        read(c, buffer: Data())
    }

    private func read(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let request = HTTPRequest(buf) {
                self.handle(request, on: c)
            } else if isComplete || error != nil || buf.count > 1_000_000 {
                c.cancel()
            } else {
                self.read(c, buffer: buf)
            }
        }
    }

    private func handle(_ req: HTTPRequest, on c: NWConnection) {
        switch (req.method, req.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            respond(c, status: "200 OK", type: "text/html; charset=utf-8", body: RemoteServer.page)
        case ("GET", "/events"):
            guard authorized(req) else { return deny(c) }
            openStream(c)
        case ("POST", "/api"):
            guard authorized(req) else { return deny(c) }
            guard let json = try? JSONSerialization.jsonObject(with: req.body) as? [String: Any] else {
                return respond(c, status: "400 Bad Request", type: "application/json", body: Data(#"{"ok":false}"#.utf8))
            }
            onCommand?(json)
            respond(c, status: "200 OK", type: "application/json", body: Data(#"{"ok":true}"#.utf8))
        case ("GET", "/favicon.ico"):
            respond(c, status: "204 No Content", type: "text/plain", body: Data())
        default:
            respond(c, status: "404 Not Found", type: "text/plain", body: Data("Not found".utf8))
        }
    }

    private func authorized(_ req: HTTPRequest) -> Bool {
        req.query["code"]?.uppercased() == code
    }

    private func deny(_ c: NWConnection) {
        respond(c, status: "403 Forbidden", type: "application/json", body: Data(#"{"ok":false,"error":"bad code"}"#.utf8))
    }

    private func respond(_ c: NWConnection, status: String, type: String, body: Data) {
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
            + "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
    }

    // MARK: Event stream

    private func openStream(_ c: NWConnection) {
        let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\n"
            + "Connection: keep-alive\r\n\r\nretry: 1500\n\n"
        write(Data(head.utf8), to: c)
        streams[ObjectIdentifier(c)] = c
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c else { return }
            switch state {
            case .failed, .cancelled: self.drop(c)
            default: break
            }
        }
        watchForClose(c)
        updateClients()
        if let script = scriptProvider?() { send(event: "script", payload: ["text": script], to: c) }
        if let state = stateProvider?() { send(event: "state", payload: state, to: c) }
    }

    private func watchForClose(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, isComplete, error in
            if isComplete || error != nil {
                self?.drop(c)
                c.cancel()
            } else {
                self?.watchForClose(c)
            }
        }
    }

    private func drop(_ c: NWConnection) {
        if streams.removeValue(forKey: ObjectIdentifier(c)) != nil { updateClients() }
    }

    private func updateClients() {
        if clients != streams.count { clients = streams.count }
    }

    private func broadcast(event: String, payload: [String: Any]) {
        for c in streams.values { send(event: event, payload: payload, to: c) }
    }

    private func send(event: String, payload: [String: Any], to c: NWConnection) {
        guard let json = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: json, encoding: .utf8) else { return }
        write(Data("event: \(event)\ndata: \(text)\n\n".utf8), to: c)
    }

    private func write(_ data: Data, to c: NWConnection) {
        c.send(content: data, completion: .contentProcessed { [weak self] error in
            if error != nil { self?.drop(c); c.cancel() }
        })
    }

    // MARK: Helpers

    static func makeCode() -> String {
        let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789") // no 0/O, 1/I/L
        return String((0..<6).map { _ in alphabet.randomElement()! })
    }

    static func localIPv4() -> [String] {
        var result: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  (ifa.ifa_flags & UInt32(IFF_UP)) != 0, (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                result.append(String(cString: host))
            }
        }
        return result
    }

    static let page: Data = {
        if let url = Bundle.main.url(forResource: "remote", withExtension: "html"), let data = try? Data(contentsOf: url) {
            return data
        }
        return Data("<h1>Cue</h1><p>The helper page is missing from this build. Run ./build.sh.</p>".utf8)
    }()
}

struct HTTPRequest {
    let method: String
    let path: String
    let query: [String: String]
    let body: Data

    /// Returns nil until the full request (headers plus Content-Length body) has arrived.
    init?(_ data: Data) {
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: data[..<headerEnd.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { return nil }

        var length = 0
        for line in lines.dropFirst() {
            let kv = line.split(separator: ":", maxSplits: 1)
            if kv.count == 2, kv[0].lowercased() == "content-length" {
                length = Int(kv[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        let bodyStart = headerEnd.upperBound
        guard data.count - bodyStart >= length else { return nil }

        method = String(parts[0])
        let components = URLComponents(string: "http://localhost" + parts[1])
        path = components?.path ?? "/"
        var q: [String: String] = [:]
        for item in components?.queryItems ?? [] { q[item.name] = item.value ?? "" }
        query = q
        body = data.subdata(in: bodyStart..<(bodyStart + length))
    }
}
