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

public struct AIProvider: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var name = ""
    public var kind: AIProviderProtocol = .openAI
    public var baseURL = ""
    public var apiKey = ""
    public var models: [String] = []
    public var acceptsImages = false

    public init() {}

    public func validated() throws -> AIProvider {
        var provider = self
        provider.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        provider.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if provider.baseURL.isEmpty { provider.baseURL = kind.defaultURL }
        provider.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        provider.models = models.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !provider.name.isEmpty, !provider.models.isEmpty, !provider.apiKey.contains(where: \.isNewline) else {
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
            provider.models.map { AIModelChoice(providerID: provider.id, model: $0) }
        }
    }

    public mutating func save(_ value: AIProvider) throws {
        let value = try value.validated()
        if let index = providers.firstIndex(where: { $0.id == value.id }) {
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
        providers.first { $0.id == choice.providerID && $0.models.contains(choice.model) }
    }
}

public enum AIProviderError: Error {
    case configuration, address, credentials, response, status(Int)
}

public enum AIProviderRequest {
    public static func make(provider: AIProvider, model: String, system: String, text: String, jpeg: Data? = nil) throws -> URLRequest {
        guard provider.models.contains(model) else { throw AIProviderError.configuration }
        var request = URLRequest(url: try provider.endpoint(), timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var content: [[String: Any]] = [["type": "text", "text": text]]
        if let jpeg {
            guard provider.acceptsImages else { throw AIProviderError.configuration }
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
            body["messages"] = [
                ["role": "system", "content": system],
                ["role": "user", "content": jpeg == nil ? text as Any : content]
            ]
        case .anthropic:
            if !provider.apiKey.isEmpty { request.setValue(provider.apiKey, forHTTPHeaderField: "x-api-key") }
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body["max_tokens"] = 1024
            body["system"] = system
            body["messages"] = [["role": "user", "content": content]]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public static func text(_ data: Data, protocol kind: AIProviderProtocol) throws -> String {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AIProviderError.response }
        let text: String?
        switch kind {
        case .openAI:
            let choice = (object["choices"] as? [[String: Any]])?.first
            text = (choice?["message"] as? [String: Any])?["content"] as? String
        case .anthropic:
            text = (object["content"] as? [[String: Any]])?
                .filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIProviderError.response }
        return text
    }
}
