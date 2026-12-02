import Combine
import StoreKit

@MainActor final class AIControlAccess: ObservableObject {
    static let productID = "ai_control"
    @Published private(set) var unlocked = false
    @Published private(set) var product: Product?
    private var updates: Task<Void, Never>?

    init() {
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                guard case .verified(let transaction) = result, transaction.productID == Self.productID else { continue }
                await self.refresh()
                await transaction.finish()
            }
        }
    }

    deinit { updates?.cancel() }

    func refresh() async {
        #if DEBUG
        unlocked = true
        #else
        var owned = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.productID == Self.productID,
               transaction.revocationDate == nil, transaction.productType == .nonConsumable {
                owned = true
            }
        }
        unlocked = owned
        #endif
    }

    func loadProduct() async throws {
        product = try await Product.products(for: [Self.productID]).first { $0.type == .nonConsumable }
    }

    func purchase() async throws {
        guard let product else { return }
        if case .success(let result) = try await product.purchase(),
           case .verified(let transaction) = result, transaction.productID == Self.productID {
            await refresh()
            await transaction.finish()
        }
    }

    func restore() async throws {
        try await AppStore.sync()
        await refresh()
    }
}
