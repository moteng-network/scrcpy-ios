import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct ProxySettings: Codable, Equatable {
    public var enabled = false
    public var type = "socks5"
    public var host = ""
    public var port = 1080
    public var username = ""
    public var password = ""
    public init() {}
    public init(from decoder: Decoder) throws {
        self.init(); let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? type
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? host
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? port
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? username
        password = try c.decodeIfPresent(String.self, forKey: .password) ?? password
    }
    public func validate() throws {
        guard enabled else { return }
        guard ["http", "https", "socks5"].contains(type), !host.isEmpty, !host.contains("://"), !host.contains(where: { $0.isWhitespace || $0 == "/" }), (1...65535).contains(port) else { throw ProxyFailure.settings }
        guard !username.contains(":"), username.utf8.count <= 255, password.utf8.count <= 255, !username.isEmpty || password.isEmpty else { throw ProxyFailure.credentials }
    }
}

public enum ProxyFailure: Error, LocalizedError, Equatable {
    case settings, credentials, authentication, connection, response, headerTooLarge, target, transport, tls
    public var errorDescription: String? {
        switch self {
        case .transport: return "Could not connect to proxy"
        case .tls: return "Secure proxy connection failed"
        case .settings: return "Invalid proxy host, type or port"
        case .credentials: return "Invalid proxy credentials"
        case .authentication: return "Proxy authentication rejected"
        case .connection: return "Proxy target connection rejected"
        case .response: return "Invalid proxy response"
        case .headerTooLarge: return "Proxy response header too large"
        case .target: return "Invalid proxy target"
        }
    }
}

/// Reads only the proxy response, retaining all subsequent ADB bytes for the ADB transport.
enum ProxyHandshake {
    static func negotiate(_ proxy: ProxySettings, host: String, port: Int, read: (Int) throws -> Data, write: (Data) throws -> Void) throws {
        try proxy.validate()
        let host = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        guard !host.isEmpty, !host.contains(where: { $0.isWhitespace || $0 == "/" }), (1...65535).contains(port) else { throw ProxyFailure.target }
        func byte() throws -> UInt8 { let data = try read(1); guard data.count == 1, let value = data.first else { throw ProxyFailure.response }; return value }
        if proxy.type == "socks5" {
            let auth = !proxy.username.isEmpty
            try write(Data([5, 1, auth ? 2 : 0]))
            guard try byte() == 5, try byte() == (auth ? 2 : 0) else { throw ProxyFailure.authentication }
            if auth {
                let user = Data(proxy.username.utf8), password = Data(proxy.password.utf8)
                try write(Data([1, UInt8(user.count)]) + user + Data([UInt8(password.count)]) + password)
                guard try byte() == 1, try byte() == 0 else { throw ProxyFailure.authentication }
            }
            var request = Data([5, 1, 0])
            if host.contains(":") {
                var address = in6_addr()
                guard inet_pton(AF_INET6, host, &address) == 1 else { throw ProxyFailure.target }
                request.append(4); request += withUnsafeBytes(of: &address) { Data($0) }
            } else {
                let bytes = Data((URL(string: "http://" + host)?.host ?? host).utf8)
                guard (1...255).contains(bytes.count) else { throw ProxyFailure.target }
                request += Data([3, UInt8(bytes.count)]) + bytes
            }
            request.appendBE(UInt16(port)); try write(request)
            let version = try byte(), status = try byte(), reserved = try byte(), type = try byte()
            guard version == 5, status == 0, reserved == 0 else { throw ProxyFailure.connection }
            let length: Int
            switch type { case 1: length = 4; case 4: length = 16; case 3: length = Int(try byte()); default: throw ProxyFailure.response }
            _ = try read(length + 2)
        } else {
            let authority = (host.contains(":") ? "[\(host)]" : host) + ":\(port)"
            var text = "CONNECT \(authority) HTTP/1.1\r\nHost: \(authority)\r\n"
            if !proxy.username.isEmpty { text += "Proxy-Authorization: Basic " + Data("\(proxy.username):\(proxy.password)".utf8).base64EncodedString() + "\r\n" }
            try write(Data((text + "\r\n").utf8))
            var header = Data(), tail: UInt32 = 0
            while header.count < 16384 {
                let value = try byte(); header.append(value); tail = (tail << 8) | UInt32(value)
                if header.count >= 4, tail == 0x0d0a0d0a {
                    let first = String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n")[0]
                    let fields = first.split(separator: " ", maxSplits: 2)
                    guard fields.count >= 2, ["HTTP/1.0", "HTTP/1.1"].contains(String(fields[0])), let code = Int(fields[1]), (200...299).contains(code) else { throw first.contains(" 407") ? ProxyFailure.authentication : ProxyFailure.connection }
                    return
                }
            }
            throw ProxyFailure.headerTooLarge
        }
    }
}
