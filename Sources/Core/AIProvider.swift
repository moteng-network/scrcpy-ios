import Foundation

public enum AIProviderProtocol: String, Codable, CaseIterable {
    case openAI, anthropic

    public var defaultURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com"
        }
    }
}

public enum AIReasoningEffort: String, Codable, CaseIterable {
    case standard, low, medium, high
}

public struct AIProviderModel: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var name: String
    public var acceptsImages: Bool
    public var reasoning: AIReasoningEffort = .standard
    public static let defaultContextSize = 256_000
    public static let defaultOutputLimit = 64_000
    public var contextSize: Int?
    public var outputLimit: Int?

    public init(name: String = "", acceptsImages: Bool = false) {
        self.name = name
        self.acceptsImages = acceptsImages
    }

    public func validated() throws -> Self {
        var value = self
        value.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.name.isEmpty, !value.name.contains(where: \.isNewline),
              contextSize.map({ (2048...10_000_000).contains($0) }) ?? true,
              outputLimit.map({ (1...10_000_000).contains($0) }) ?? true else { throw AIProviderError.model }
        return value
    }

    public var inputBudget: Int { contextSize ?? Self.defaultContextSize }
    public var maximumOutput: Int { outputLimit ?? Self.defaultOutputLimit }
}

public struct AIProvider: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var name = ""
    public var kind: AIProviderProtocol = .openAI
    public var baseURL = ""
    public var apiKey = ""
    public var models: [AIProviderModel] = []

    public init() {}

    private enum CodingKeys: String, CodingKey { case id, name, kind, baseURL, apiKey, models, acceptsImages }

    public init(from decoder: Decoder) throws {
        let stored = try decoder.container(keyedBy: CodingKeys.self)
        id = try stored.decode(UUID.self, forKey: .id)
        name = try stored.decode(String.self, forKey: .name)
        kind = try stored.decode(AIProviderProtocol.self, forKey: .kind)
        baseURL = try stored.decode(String.self, forKey: .baseURL)
        apiKey = try stored.decode(String.self, forKey: .apiKey)
        if let names = try? stored.decode([String].self, forKey: .models) {
            let images = try stored.decodeIfPresent(Bool.self, forKey: .acceptsImages) ?? false
            models = names.map { AIProviderModel(name: $0, acceptsImages: images) }
        } else {
            models = try stored.decode([AIProviderModel].self, forKey: .models)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var stored = encoder.container(keyedBy: CodingKeys.self)
        try stored.encode(id, forKey: .id)
        try stored.encode(name, forKey: .name)
        try stored.encode(kind, forKey: .kind)
        try stored.encode(baseURL, forKey: .baseURL)
        try stored.encode(apiKey, forKey: .apiKey)
        try stored.encode(models, forKey: .models)
    }

    public func model(named name: String) -> AIProviderModel? { models.first { $0.name == name } }

    public func validated() throws -> AIProvider {
        var provider = self
        provider.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        provider.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if provider.baseURL.isEmpty { provider.baseURL = kind.defaultURL }
        provider.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        provider.models = try models.map { try $0.validated() }
        guard !provider.name.isEmpty, !provider.models.isEmpty, !provider.apiKey.contains(where: \.isNewline),
              Set(provider.models.map(\.name)).count == provider.models.count else {
            throw AIProviderError.configuration
        }
        _ = try provider.endpoint()
        return provider
    }

    public func endpoint() throws -> URL {
        guard var parts = URLComponents(string: baseURL.isEmpty ? kind.defaultURL : baseURL),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil, parts.query == nil else {
            throw AIProviderError.address
        }
        let path = parts.percentEncodedPath.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        switch kind {
        case .openAI:
            parts.percentEncodedPath = path.hasSuffix("/chat/completions") ? path
                : (path.isEmpty ? "/v1" : path) + "/chat/completions"
        case .anthropic:
            parts.percentEncodedPath = path.hasSuffix("/messages") ? path
                : path + (path.hasSuffix("/v1") ? "/messages" : "/v1/messages")
        }
        guard let url = parts.url else { throw AIProviderError.address }
        return url
    }
}

public struct AIModelChoice: Codable, Hashable {
    public var providerID: UUID
    public var model: String
    public init(providerID: UUID, model: String) {
        self.providerID = providerID
        self.model = model
    }
}

public struct AIProviders: Codable {
    public var providers: [AIProvider] = []
    public var selection: AIModelChoice?
    public var control = AIControlSettings()

    public init() {}

    private enum CodingKeys: String, CodingKey { case providers, selection, control }
    public init(from decoder: Decoder) throws {
        let stored = try decoder.container(keyedBy: CodingKeys.self)
        providers = try stored.decode([AIProvider].self, forKey: .providers)
        selection = try stored.decodeIfPresent(AIModelChoice.self, forKey: .selection)
        control = try stored.decodeIfPresent(AIControlSettings.self, forKey: .control) ?? AIControlSettings()
    }

    public var choices: [AIModelChoice] {
        providers.flatMap { provider in
            provider.models.map { AIModelChoice(providerID: provider.id, model: $0.name) }
        }
    }

    public mutating func save(_ value: AIProvider) throws {
        let value = try value.validated()
        if let index = providers.firstIndex(where: { $0.id == value.id }) {
            if let choice = selection, choice.providerID == value.id,
               let original = providers[index].model(named: choice.model),
               let updated = value.models.first(where: { $0.id == original.id }) {
                selection = AIModelChoice(providerID: value.id, model: updated.name)
            }
            providers[index] = value
        } else {
            providers.append(value)
        }
        reconcile()
    }

    public mutating func delete(_ id: UUID) {
        providers.removeAll { $0.id == id }
        reconcile()
    }

    public mutating func reconcile() {
        let options = choices
        if selection.map(options.contains) != true { selection = options.first }
    }

    public func provider(for choice: AIModelChoice) -> AIProvider? {
        providers.first { $0.id == choice.providerID && $0.model(named: choice.model) != nil }
    }
}

public enum AIProviderError: Error {
    case configuration, model, context, address, credentials, response, status(Int, retryAfter:Int? = nil)
}

public enum AIModelRetry {
    public static let limit=3

    public static func retryAfter(_ header:String?, now:Date=Date()) -> Int? {
        guard let value=header?.trimmingCharacters(in:.whitespacesAndNewlines) else { return nil }
        if let seconds=Int(value) { return seconds >= 0 ? seconds : nil }
        let format=DateFormatter()
        format.locale=Locale(identifier:"en_US_POSIX")
        format.timeZone=TimeZone(secondsFromGMT:0)
        format.dateFormat="EEE, dd MMM yyyy HH:mm:ss z"
        guard let date=format.date(from:value) else { return nil }
        return max(0,Int(ceil(date.timeIntervalSince(now))))
    }

    static func delay(_ error:Error, retry:Int) -> Int? {
        let backoff=1 << (retry-1)
        if case let AIProviderError.status(code,after)=error {
            guard code == 429 || code == 408 || (500...599).contains(code) else { return nil }
            return after ?? (code == 429 && retry == 1 ? 0 : backoff)
        }
        if case AIProviderError.response=error { return backoff }
        if let network=error as? URLError {
            switch network.code {
            case .timedOut,.networkConnectionLost,.cannotConnectToHost,.cannotFindHost,
                 .dnsLookupFailed,.notConnectedToInternet,.badServerResponse: return backoff
            default: return nil
            }
        }
        if error is AIControlMove.ReplyError { return 0 }
        if case AIControlFailure.truncatedReply=error { return 0 }
        return nil
    }

    @MainActor public static func run(
        request: (Int,String) async throws -> AIControlMove,
        onRetry: (Error,Int,Int) throws -> Void
    ) async throws -> AIControlMove {
        var attempt=1
        var repair=""
        while true {
            try Task.checkCancellation()
            do { return try await request(attempt,repair) }
            catch {
                try Task.checkCancellation()
                guard attempt <= limit, let seconds=delay(error,retry:attempt) else { throw error }
                if case AIControlFailure.truncatedReply=error {
                    repair="\nOutput was truncated. Return one short complete JSON action. Keep done.text concise. No explanation or Markdown."
                } else if let reason=error as? AIControlMove.ReplyError {
                    repair=AIControlMove.repairInstruction+" "+reason.rawValue
                }
                try onRetry(error,attempt,seconds)
                if seconds > 0 {
                    try await Task.sleep(for:.seconds(seconds))
                }
                attempt += 1
            }
        }
    }
}

public struct AIModelUsage: Codable, Equatable {
    public var input: Int?
    public var cached: Int?
    public var output: Int?

    public init(input: Int? = nil, cached: Int? = nil, output: Int? = nil) {
        self.input=input;self.cached=cached;self.output=output
    }

    public mutating func add(_ other: Self) {
        func sum(_ a: Int?, _ b: Int?) -> Int? {
            guard let b else { return a }
            let (total, overflow)=(a ?? 0).addingReportingOverflow(b)
            return overflow ? .max : total
        }
        input=sum(input,other.input);cached=sum(cached,other.cached);output=sum(output,other.output)
    }

    public var isComplete: Bool { input != nil && cached != nil && output != nil }
}

public struct AIModelReply {
    public let text: String
    public let finishReason: String?
    public let usage: AIModelUsage

    public func action() throws -> AIControlMove {
        if finishReason == "length" || finishReason == "max_tokens" { throw AIControlFailure.truncatedReply }
        return try AIControlMove.parseReply(text)
    }
}

public enum AIProviderRequest {
    public static func make(provider: AIProvider, model: String, system: String, text: String, jpeg: Data? = nil) throws -> URLRequest {
        guard let options = provider.model(named: model) else { throw AIProviderError.configuration }
        var request = URLRequest(url: try provider.endpoint(), timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var content: [[String: Any]] = [["type": "text", "text": text]]
        if let jpeg {
            guard options.acceptsImages else { throw AIProviderError.configuration }
            let image = jpeg.base64EncodedString()
            switch provider.kind {
            case .openAI:
                content.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(image)"]])
            case .anthropic:
                content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": image]])
            }
        }
        var body: [String: Any] = ["model": model]
        switch provider.kind {
        case .openAI:
            if !provider.apiKey.isEmpty { request.setValue("Bearer " + provider.apiKey, forHTTPHeaderField: "Authorization") }
            if options.reasoning != .standard { body["reasoning_effort"] = options.reasoning.rawValue }
            body["max_completion_tokens"] = options.maximumOutput
            body["messages"] = [
                ["role": "system", "content": system],
                ["role": "user", "content": jpeg == nil ? text as Any : content]
            ]
        case .anthropic:
            if !provider.apiKey.isEmpty { request.setValue(provider.apiKey, forHTTPHeaderField: "x-api-key") }
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body["max_tokens"] = options.maximumOutput
            if options.reasoning != .standard {
                body["thinking"] = ["type": "adaptive"]
                body["output_config"] = ["effort": options.reasoning.rawValue]
            }
            body["system"] = system
            body["messages"] = [["role": "user", "content": content]]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public static func text(_ data: Data, protocol kind: AIProviderProtocol) throws -> String {
        let text=try reply(data,protocol:kind).text
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw AIProviderError.response }
        return text
    }

    public static func reply(_ data: Data, protocol kind: AIProviderProtocol) throws -> AIModelReply {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AIProviderError.response }
        let usage=object["usage"] as? [String:Any] ?? [:]
        func count(_ value:Any?) -> Int? {
            guard let n=value as? Int,n>=0 else {return nil}
            return n
        }
        let text: String?
        let reason: String?
        let tokens: AIModelUsage
        switch kind {
        case .openAI:
            let choice=(object["choices"] as? [[String:Any]])?.first
            text=(choice?["message"] as? [String:Any])?["content"] as? String
            reason=choice?["finish_reason"] as? String
            let total=count(usage["prompt_tokens"])
            let cache=count((usage["prompt_tokens_details"] as? [String:Any])?["cached_tokens"])
            tokens=AIModelUsage(input:total.map { max(0,$0-(cache ?? 0)) },cached:cache,output:count(usage["completion_tokens"]))
        case .anthropic:
            text=(object["content"] as? [[String:Any]])?.filter { $0["type"] as? String=="text" }
                .compactMap { $0["text"] as? String }.joined()
            reason=object["stop_reason"] as? String
            let input=count(usage["input_tokens"])
            let created=count(usage["cache_creation_input_tokens"]) ?? 0
            tokens=AIModelUsage(input:input.map { $0+min(created,Int.max-$0) },
                                cached:count(usage["cache_read_input_tokens"]) ?? (input == nil ? nil : 0),
                                output:count(usage["output_tokens"]))
        }
        return AIModelReply(text:text ?? "",finishReason:reason,usage:tokens)
    }

}


public enum AIObservationBudget {
    public static func availableBytes(prefix: String, system: String, model: AIProviderModel, sendsImage: Bool) -> Int {
        (model.inputBudget - (sendsImage ? 1600 : 0) - 128) * 3 - prefix.utf8.count - system.utf8.count
    }

    public static func encode(_ nodes: [AIControlNode], prefix: String, system: String, model: AIProviderModel,
                              sendsImage: Bool) throws -> String {
        let encoder = JSONEncoder()
        let available = availableBytes(prefix: prefix, system: system, model: model, sendsImage: sendsImage)
        guard available >= 2 else { throw AIProviderError.context }
        var used = 2
        var observations: [String] = []
        for node in nodes {
            let encoded = try encoder.encode(node)
            let additional = encoded.count + (observations.isEmpty ? 0 : 1)
            if used + additional > available { break }
            observations.append(String(decoding: encoded, as: UTF8.self))
            used += additional
        }
        return "[" + observations.joined(separator: ",") + "]"
    }
}
