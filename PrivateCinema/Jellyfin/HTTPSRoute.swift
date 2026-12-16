import Foundation
import Network

/// A connection to one DNS address. TLS is negotiated end-to-end by the client
/// using the URL's original hostname, including SNI and certificate checks.
final class HTTPSRoute: Sendable {
    let session: URLSession
    let proxyURL: String
    private let listener: NWListener

    private init(listener: NWListener, port: NWEndpoint.Port) {
        self.listener = listener
        proxyURL = "http://127.0.0.1:\(port.rawValue)"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.proxyConfigurations = [
            ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: port))
        ]
        session = URLSession(configuration: configuration, delegate: NoHTTPRedirect(), delegateQueue: nil)
    }

    deinit {
        listener.cancel()
        session.finishTasksAndInvalidate()
    }

    static func open(host: String, port: UInt16, address: String) async throws -> HTTPSRoute {
        guard let upstreamPort = NWEndpoint.Port(rawValue: port), let upstreamIP = IPv4Address(address) else {
            throw URLError(.badURL)
        }
        let queue = DispatchQueue(label: "vesper.https-route")
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let local = NWParameters(tls: nil, tcp: tcpOptions)
        local.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: local)
        let authority = "\(host):\(port)"
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            readConnect(connection, authority: authority, endpoint: .hostPort(host: .ipv4(upstreamIP), port: upstreamPort),
                        queue: queue, buffer: Data())
        }
        let port = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<NWEndpoint.Port, Error>) in
                listener.stateUpdateHandler = { [weak listener] state in
                    guard let listener else { return }
                    switch state {
                    case .ready:
                        listener.stateUpdateHandler = nil
                        if let port = listener.port { continuation.resume(returning: port) }
                        else { continuation.resume(throwing: URLError(.cannotConnectToHost)) }
                    case .failed(let error):
                        listener.stateUpdateHandler = nil
                        continuation.resume(throwing: error)
                    case .cancelled:
                        listener.stateUpdateHandler = nil
                        continuation.resume(throwing: CancellationError())
                    default: break
                    }
                }
                listener.start(queue: queue)
            }
        } onCancel: {
            listener.cancel()
        }
        return HTTPSRoute(listener: listener, port: port)
    }

    private static func readConnect(_ client: NWConnection, authority: String, endpoint: NWEndpoint,
                                    queue: DispatchQueue, buffer: Data) {
        let limit = 8192
        client.receive(minimumIncompleteLength: 1, maximumLength: limit - buffer.count) { bytes, _, complete, error in
            guard error == nil, !complete, let bytes, !bytes.isEmpty else { client.cancel(); return }
            let header = buffer + bytes
            guard let boundary = header.range(of: Data("\r\n\r\n".utf8)) else {
                if header.count >= limit { client.cancel() }
                else { readConnect(client, authority: authority, endpoint: endpoint, queue: queue, buffer: header) }
                return
            }
            let request = String(decoding: header[..<boundary.lowerBound], as: UTF8.self)
            let fields = request.split(separator: "\r\n").first?.split(separator: " ") ?? []
            guard fields.count == 3, fields[0] == "CONNECT", fields[1].lowercased() == authority.lowercased(),
                  fields[2] == "HTTP/1.1" || fields[2] == "HTTP/1.0" else { client.cancel(); return }

            let upstreamTCP = NWProtocolTCP.Options()
            upstreamTCP.noDelay = true
            let upstream = NWConnection(to: endpoint, using: NWParameters(tls: nil, tcp: upstreamTCP))
            let pending = Data(header[boundary.upperBound...])
            queue.asyncAfter(deadline: .now() + 4) { [weak upstream] in
                guard let upstream else { return }
                if case .ready = upstream.state { return }
                upstream.cancel()
                client.cancel()
            }
            upstream.stateUpdateHandler = { [weak upstream] state in
                guard let upstream else { return }
                switch state {
                case .ready:
                    upstream.stateUpdateHandler = nil
                    client.send(content: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8),
                                completion: .contentProcessed { error in
                        guard error == nil else { upstream.cancel(); client.cancel(); return }
                        pump(upstream, to: client)
                        if pending.isEmpty { pump(client, to: upstream) }
                        else {
                            upstream.send(content: pending, completion: .contentProcessed { error in
                                if error == nil { pump(client, to: upstream) }
                                else { client.cancel(); upstream.cancel() }
                            })
                        }
                    })
                case .failed, .cancelled:
                    upstream.stateUpdateHandler = nil
                    upstream.cancel()
                    client.cancel()
                default: break
                }
            }
            upstream.start(queue: queue)
        }
    }

    private static func pump(_ source: NWConnection, to target: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { bytes, _, complete, error in
            guard error == nil else { source.cancel(); target.cancel(); return }
            if let bytes, !bytes.isEmpty {
                target.send(content: bytes, completion: .contentProcessed { error in
                    if error != nil || complete { source.cancel(); target.cancel() }
                    else { pump(source, to: target) }
                })
            } else if complete {
                source.cancel()
                target.cancel()
            } else {
                pump(source, to: target)
            }
        }
    }
}

final class NoHTTPRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

actor HTTPSRoutes {
    static let shared = HTTPSRoutes()
    private var routes: [String: HTTPSRoute] = [:]
    private var lookups: [String: Task<HTTPSRoute?, Never>] = [:]

    func current(_ address: URL) -> HTTPSRoute? { routes[address.absoluteString] }

    func forget(_ address: URL, route: HTTPSRoute) {
        let key = address.absoluteString
        if routes[key] === route { routes.removeValue(forKey: key) }
    }

    func prepare(_ address: URL, publicURL: URL, afterFailure: Bool = false) async -> HTTPSRoute? {
        guard address.scheme == "https", let host = address.host,
              let port = UInt16(exactly: address.port ?? 443), afterFailure || port != 443 else { return nil }

        let key = address.absoluteString
        if let selected = routes[key] { return selected }
        if let prior = lookups[key] {
            let result = await prior.value
            if let result { routes[key] = result }
            return result
        }

        let lookup = Task<HTTPSRoute?, Never> {
            let candidates = await Task.detached(priority: .utility) { Self.resolve(host) }.value
            guard candidates.count > 1 else { return nil }
            return await withTaskGroup(of: HTTPSRoute?.self) { group in
                for candidate in candidates.prefix(8) {
                    group.addTask {
                        do {
                            let route = try await HTTPSRoute.open(host: host, port: port, address: candidate)
                            let request = URLRequest(url: publicURL, timeoutInterval: 5)
                            let (data, response) = try await route.session.data(for: request)
                            guard (response as? HTTPURLResponse)?.statusCode == 200,
                                  let info = try? JSONDecoder().decode(PublicInfo.self, from: data),
                                  !info.id.isEmpty else { return nil }
                            return route
                        } catch { return nil }
                    }
                }
                for await result in group {
                    if let result {
                        group.cancelAll()
                        return result
                    }
                }
                return nil
            }
        }
        lookups[key] = lookup
        let result = await lookup.value
        lookups.removeValue(forKey: key)
        if let result { routes[key] = result }
        return result
    }

    private struct PublicInfo: Decodable {
        let id: String
        enum CodingKeys: String, CodingKey { case pascal = "Id", camel = "id" }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decodeIfPresent(String.self, forKey: .pascal) ?? values.decode(String.self, forKey: .camel)
        }
    }

    private nonisolated static func resolve(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let head = result else { return [] }
        defer { freeaddrinfo(head) }
        var entries: [String] = []
        var node: UnsafeMutablePointer<addrinfo>? = head
        while let entry = node?.pointee {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(entry.ai_addr, entry.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                let value = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
                if !entries.contains(value) { entries.append(value) }
            }
            node = entry.ai_next
        }
        return entries
    }
}
