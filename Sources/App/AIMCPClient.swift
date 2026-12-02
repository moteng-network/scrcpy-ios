import Foundation
import ScrcpyCore

enum AIMCPClient {
    private static let offeredVersion = "2025-11-25"
    private static let supportedVersions = [offeredVersion, "2025-06-18", "2025-03-26"]

    struct Connection {
        let server: AIMCPServer
        let version: String
        let sessionID: String?

        func call(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
            let (result, _) = try await AIMCPClient.request(server, method, params, version: version, sessionID: sessionID)
            return result
        }

        func list() async throws -> [AIMCPTool] {
            var tools: [AIMCPTool] = []
            var cursor: String?
            repeat {
                let result = try await call("tools/list", cursor.map { ["cursor": $0] } ?? [:])
                guard let page = result["tools"] as? [[String: Any]] else { throw AIProviderError.response }
                for item in page {
                    guard tools.count < 128, let name = item["name"] as? String, !name.isEmpty, name.count <= 128,
                          !tools.contains(where: { $0.name == name }),
                          let schema = item["inputSchema"] as? [String: Any],
                          let definition = String(data: try JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys]),
                                                  encoding: .utf8), definition.utf8.count <= 8192 else { throw AIProviderError.response }
                    tools.append(AIMCPTool(name: name, description: String((item["description"] as? String ?? "").prefix(320)), schema: definition))
                }
                let next = result["nextCursor"] as? String
                guard next == nil || (next != cursor && !page.isEmpty) else { throw AIProviderError.response }
                cursor = next
            } while cursor != nil
            return tools
        }

        func close() {
            guard let sessionID else { return }
            let server = server, version = version
            Task.detached {
                guard var request = try? AIMCPClient.makeRequest(server, version: version, sessionID: sessionID) else { return }
                request.httpMethod = "DELETE"
                request.timeoutInterval = 5
                _ = try? await AIModelClient.session.data(for: request)
            }
        }
    }

    static func connect(_ server: AIMCPServer) async throws -> Connection {
        let (result, response) = try await request(server, "initialize", [
            "protocolVersion": offeredVersion, "capabilities": [:], "clientInfo": ["name": "scrcpy", "version": "1"]
        ])
        guard let version = result["protocolVersion"] as? String, supportedVersions.contains(version),
              let capabilities = result["capabilities"] as? [String: Any], capabilities["tools"] is [String: Any] else {
            throw AIProviderError.response
        }
        let sessionID = response.value(forHTTPHeaderField: "Mcp-Session-Id")
        let connection = Connection(server: server, version: version, sessionID: sessionID)
        do {
            _ = try await request(server, "notifications/initialized", [:], version: version, sessionID: sessionID, notification: true)
            return connection
        } catch {
            connection.close()
            throw error
        }
    }

    static func output(_ result: [String: Any]) throws -> String {
        let text = (result["content"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
        let value: [String: Any] = ["isError": result["isError"] as? Bool ?? false,
                                    "result": result["structuredContent"] ?? text.joined(separator: "\n")]
        return String(String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self).prefix(4096))
    }

    private static func makeRequest(_ server: AIMCPServer, version: String?, sessionID: String?) throws -> URLRequest {
        var request = URLRequest(url: try server.endpoint(), timeoutInterval: 25)
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if !server.token.isEmpty { request.setValue("Bearer " + server.token, forHTTPHeaderField: "Authorization") }
        request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version")
        request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
        return request
    }

    private static func request(_ server: AIMCPServer, _ method: String, _ params: [String: Any],
                                version: String? = nil, sessionID: String? = nil, notification: Bool = false) async throws
        -> ([String: Any], HTTPURLResponse) {
        let id = UUID().uuidString
        var message: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if !params.isEmpty { message["params"] = params }
        if !notification { message["id"] = id }
        var request = try makeRequest(server, version: version, sessionID: sessionID)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: message)
        let (bytes, response) = try await AIModelClient.session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw AIProviderError.response }
        guard (200..<300).contains(http.statusCode) else { throw AIProviderError.status(http.statusCode) }
        if notification { return ([:], http) }
        var payload = Data()
        if http.mimeType == "text/event-stream" {
            var event = Data()
            var count = 0
            for try await byte in bytes {
                count += 1
                guard count <= 262_144 else { throw AIProviderError.response }
                if byte != 10 { payload.append(byte); continue }
                if payload.last == 13 { payload.removeLast() }
                let line = String(decoding: payload, as: UTF8.self)
                payload.removeAll(keepingCapacity: true)
                if line.hasPrefix("data:") {
                    if !event.isEmpty { event.append(10) }
                    let data = line.dropFirst(5)
                    event.append(contentsOf: (data.first == " " ? data.dropFirst() : data).utf8)
                } else if line.isEmpty && !event.isEmpty {
                    if let result = try reply(event, id: id) { return (result, http) }
                    event.removeAll(keepingCapacity: true)
                }
            }
        } else {
            for try await byte in bytes {
                guard payload.count < 262_144 else { throw AIProviderError.response }
                payload.append(byte)
            }
            if let result = try reply(payload, id: id) { return (result, http) }
        }
        throw AIProviderError.response
    }

    private static func reply(_ data: Data, id: String) throws -> [String: Any]? {
        guard let message = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              message["jsonrpc"] as? String == "2.0", message["id"] as? String == id else { return nil }
        guard let result = message["result"] as? [String: Any], message["error"] == nil else { throw AIProviderError.response }
        return result
    }
}
