import Foundation

public enum AIControlTool: String, CaseIterable, Codable, Identifiable {
    case tap, point, swipe, back, home, text, image, key, rotate, vibrate, display, power
    case openSettings = "open_settings"
    case searchWeb = "search_web"
    case currentTime = "current_time", location, calculate
    case listFiles = "list_files", readFile = "read_file", writeFile = "write_file"

    public enum Group: CaseIterable { case interface, device, environment, workspace }

    public var group: Group {
        switch self {
        case .rotate,.vibrate,.display,.power: return .device
        case .currentTime,.location,.calculate: return .environment
        case .listFiles,.readFile,.writeFile: return .workspace
        default: return .interface
        }
    }
    public var id: String { rawValue }

    public var example: String {
        switch self {
        case .tap: return #"{"action":"tap","node":1}"#
        case .point: return #"{"action":"point","x":500,"y":500}"#
        case .swipe: return #"{"action":"swipe","x":500,"y":800,"toX":500,"toY":250}"#
        case .back: return #"{"action":"back"}"#
        case .home: return #"{"action":"home"}"#
        case .text: return #"{"action":"text","text":"value"}"#
        case .image: return #"{"action":"image"}"#
        case .key: return #"{"action":"key","key":"enter","modifiers":["ctrl"]}"#
        case .rotate: return #"{"action":"rotate","direction":"left"}"#
        case .vibrate: return #"{"action":"vibrate","durationMs":200}"#
        case .display: return #"{"action":"display","on":true}"#
        case .searchWeb: return #"{"action":"search_web","arguments":{"engine":"baidu","query":"明天天气"}}"#
        case .openSettings: return #"{"action":"open_settings","page":"storage"}"#
        case .power: return #"{"action":"power"}"#
        case .currentTime: return #"{"action":"current_time"}"#
        case .location: return #"{"action":"location"}"#
        case .calculate: return #"{"action":"calculate","arguments":{"operation":"add","left":"0.1","right":"0.2"}}"#
        case .listFiles: return #"{"action":"list_files"}"#
        case .readFile: return #"{"action":"read_file","arguments":{"name":"notes.md"}}"#
        case .writeFile: return #"{"action":"write_file","arguments":{"name":"notes.md","contents":"Notes"}}"#
        }
    }
}

public struct AIControlSettings: Codable {
    public var tools: [String: Bool] = [:]
    public var city: String?
    public var diagnosticsEnabled: Bool?
    public var stepLimit: Int?
    public static let defaultStepLimit=64
    public static let maximumStepLimit=200
    public var effectiveStepLimit: Int { Self.validStepLimit(stepLimit) ?? Self.defaultStepLimit }
    public static func validStepLimit(_ value: Int?) -> Int? {
        guard let value,(1...maximumStepLimit).contains(value) else { return nil }
        return value
    }
    public var skills: [AISkill] = []
    public var servers: [AIMCPServer] = []
    public init() {}

    public func allows(_ tool: AIControlTool) -> Bool { tools[tool.rawValue] ?? true }
}

public struct AISkill: Codable, Identifiable {
    public var id = UUID()
    public var name = ""
    public var instructions = ""
    public var enabled = true
    public init() {}

    public func validated() throws -> Self {
        var skill = self
        skill.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        skill.instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !skill.name.isEmpty, skill.name.count <= 100, !skill.instructions.isEmpty,
              skill.instructions.utf8.count <= 16_384 else { throw AIProviderError.configuration }
        return skill
    }
}

public struct AIMCPServer: Codable, Identifiable {
    public var id = UUID()
    public var name = ""
    public var address = ""
    public var token = ""
    public var enabled = false
    public var tools: [AIMCPTool] = []
    public var allowed: Set<String> = []
    public init() {}

    public func endpoint() throws -> URL {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: address), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.fragment == nil, let url = parts.url else { throw AIProviderError.address }
        return url
    }

    public func validated() throws -> Self {
        var server = self
        server.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        server.address = try endpoint().absoluteString
        server.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.name.isEmpty, server.name.count <= 100, !server.token.contains(where: \.isNewline) else {
            throw AIProviderError.configuration
        }
        return server
    }
}

public struct AIMCPTool: Codable, Identifiable, Equatable {
    public let name: String
    public let description: String
    public let schema: String
    public var id: String { name }
    public init(name: String, description: String, schema: String) {
        self.name = name
        self.description = description
        self.schema = schema
    }
}

public struct AIKeyStroke {
    public let code: UInt32
    public let meta: UInt32

    private static let named: [String: UInt32] = [
        "escape": 111, "tab": 61, "enter": 66, "space": 62, "backspace": 67, "delete": 112,
        "up": 19, "down": 20, "left": 21, "right": 22, "center": 23, "pageup": 92, "pagedown": 93,
        "home": 122, "end": 123, "insert": 124, "menu": 82, "period": 56, "recents": 187
    ]
    private static let modifiers: [String: UInt32] = ["shift": 0x41, "ctrl": 0x3000, "alt": 0x12, "meta": 0x30000]
    public static let description = "key accepts escape/tab/enter/space/backspace/delete, up/down/left/right/center, pageup/pagedown/home/end/insert, menu/recents/period, a-z, 0-9, f1-f12. Optional modifiers: ctrl/alt/shift/meta. key home moves the text cursor; action home opens Android Home."

    public init(key: String, modifiers: [String]) throws {
        let key = key.lowercased()
        if let named = Self.named[key] { code = named }
        else if key.utf8.count == 1, let byte = key.utf8.first, (97...122).contains(byte) { code = UInt32(byte - 97) + 29 }
        else if key.utf8.count == 1, let byte = key.utf8.first, (48...57).contains(byte) { code = UInt32(byte - 48) + 7 }
        else if key.hasPrefix("f"), let number = UInt32(key.dropFirst()), (1...12).contains(number), key == "f\(number)" {
            code = 130 + number
        } else { throw AIControlFailure.unreadable }
        guard modifiers.count <= 4 else { throw AIControlFailure.unreadable }
        var meta: UInt32 = 0
        for modifier in modifiers {
            guard let bit = Self.modifiers[modifier.lowercased()], meta & bit == 0 else { throw AIControlFailure.unreadable }
            meta |= bit
        }
        self.meta = meta
    }
}
