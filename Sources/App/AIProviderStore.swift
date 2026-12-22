import Foundation
import Combine
import Security
import ScrcpyCore

@MainActor final class AIProviderStore: ObservableObject {
    @Published private(set) var configuration = AIProviders()
    @Published private(set) var unableToLoad = false

    private let item: [String: Any]

    init() {
        var service = "cn.oh-my-term.scrcpy.ai.providers"
        #if DEBUG
        if let id = ProcessInfo.processInfo.environment["SCRCPY_AI_TEST_STORE"], let uuid = UUID(uuidString: id) {
            service += ".ui-test." + uuid.uuidString
        }
        #endif
        item = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                kSecAttrAccount as String: "configuration"]
        do { try load() }
        catch { unableToLoad = true }
    }

    private func load() throws {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return }
        guard status == errSecSuccess, let data = result as? Data else { throw AIProviderError.credentials }
        var loaded = try JSONDecoder().decode(AIProviders.self, from: data)
        loaded.reconcile()
        configuration = loaded
    }

    func save(_ provider: AIProvider) throws {
        var next = configuration
        try next.save(provider)
        try persist(next)
    }

    func delete(_ id: UUID) throws {
        var next = configuration
        next.delete(id)
        try persist(next)
    }

    func select(_ choice: AIModelChoice) throws {
        guard configuration.provider(for: choice) != nil else { throw AIProviderError.configuration }
        var next = configuration
        next.selection = choice
        try persist(next)
    }

    func updateControl(_ update: (inout AIControlSettings) -> Void) throws {
        var next = configuration
        update(&next.control)
        try persist(next)
    }

    private func persist(_ next: AIProviders) throws {
        guard !unableToLoad else { throw AIProviderError.credentials }
        let data = try JSONEncoder().encode(next)
        let attributes = [kSecValueData as String: data] as CFDictionary
        var status = SecItemUpdate(item as CFDictionary, attributes)
        if status == errSecItemNotFound {
            var newItem = item
            newItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            newItem[kSecValueData as String] = data
            status = SecItemAdd(newItem as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw AIProviderError.credentials }
        configuration = next
    }
}

private final class AIRequestDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum AIModelClient {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config, delegate: AIRequestDelegate(), delegateQueue: nil)
    }()

    static func send(provider: AIProvider, model: String, system: String, text: String, jpeg: Data? = nil) async throws -> String {
        let reply=try await request(provider:provider,model:model,system:system,text:text,jpeg:jpeg)
        guard !reply.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw AIProviderError.response }
        return reply.text
    }

    static func request(provider: AIProvider, model: String, system: String, text: String, jpeg: Data? = nil) async throws -> AIModelReply {
        let request = try AIProviderRequest.make(provider: provider, model: model, system: system, text: text, jpeg: jpeg)
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw AIProviderError.response }
        guard (200..<300).contains(response.statusCode) else {
            let delay=AIModelRetry.retryAfter(response.value(forHTTPHeaderField:"Retry-After"))
            throw AIProviderError.status(response.statusCode,retryAfter:delay)
        }
        guard data.count <= 1_048_576 else { throw AIProviderError.response }
        return try AIProviderRequest.reply(data, protocol: provider.kind)
    }
}
