import Foundation
import RevenueCat

/// iap-04: pure rules of the store-purchase bridge (mirror of android StorePolicy.java).
enum StorePolicy {
    static let purchased = "purchased"
    static let cancelled = "cancelled"
    static let pending = "pending"
    static let failed = "failed"
    static let maxId = 256

    /// A real Apple public SDK key (appl_...), not the build's placeholder. Unconfigured builds hide the capability.
    static func keyConfigured(_ key: String?) -> Bool {
        guard let key = key else { return false }
        return key.hasPrefix("appl_") && key.count > 8 && !key.contains("PLACEHOLDER")
    }

    /// Non-blank and bounded, or nil.
    static func validId(_ id: String?) -> String? {
        guard let id = id, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, id.count <= maxId else { return nil }
        return id
    }
}

struct StoreError: Error { let message: String }

/// The `store-purchase` capability, natively. RevenueCat (StoreKit underneath) does the buying; this class lists
/// offerings with localized prices, runs a purchase or restore, and reports an OUTCOME only. Entitlement is the
/// backend's call: it changes when the backend has the store event (PRD cross-repo contract).
@MainActor
final class StoreBridge {
    static let methods: Set<String> = ["storeOfferings", "storePurchase", "storeRestore", "storeManageSubscriptions", "storeSetUser", "storeClearUser"]

    /// Configure RevenueCat once; nil (nothing configured) when the build carries no real public key.
    static func configuredIfAvailable() -> StoreBridge? {
        let key = Bundle.main.object(forInfoDictionaryKey: "RevenueCatPublicKey") as? String
        guard StorePolicy.keyConfigured(key), let key = key else { return nil }
        if !Purchases.isConfigured { Purchases.configure(withAPIKey: key) }
        return StoreBridge()
    }

    /// The HiveOp user id RevenueCat is logged in as. Purchases refuse until one is set.
    private var userId: String?

    func handle(_ method: String, args: [String: Any]?) async throws -> Any {
        switch method {
        case "storeSetUser":
            guard let id = StorePolicy.validId(args?["userId"] as? String) else { throw StoreError(message: "bad user id") }
            // Set only once RevenueCat has switched to this user, so no purchase runs under another id.
            userId = nil
            do { _ = try await Purchases.shared.logIn(id) } catch { throw StoreError(message: "could not set user") }
            userId = id
            return NSNull()
        case "storeClearUser":
            userId = nil
            if !Purchases.shared.isAnonymous { _ = try? await Purchases.shared.logOut() }
            return NSNull()
        case "storeOfferings":
            return try await offerings()
        case "storePurchase":
            guard let id = StorePolicy.validId(args?["productId"] as? String) else { throw StoreError(message: "bad product id") }
            guard userId != nil else { throw StoreError(message: "no user set") }
            return ["outcome": await purchase(productId: id)]
        case "storeRestore":
            guard userId != nil else { throw StoreError(message: "no user set") }
            return ["outcome": await restore()]
        case "storeManageSubscriptions":
            do { try await Purchases.shared.showManageSubscriptions() } catch { throw StoreError(message: "could not open") }
            return NSNull()
        default:
            throw StoreError(message: "unknown method")
        }
    }

    private func offerings() async throws -> [[String: String]] {
        let all: Offerings
        do { all = try await Purchases.shared.offerings() } catch { throw StoreError(message: "offerings unavailable") }
        var seen = Set<String>()
        var out: [[String: String]] = []
        for offering in all.all.values {
            for package in offering.availablePackages {
                let product = package.storeProduct
                guard seen.insert(product.productIdentifier).inserted else { continue }
                out.append(["id": product.productIdentifier, "price": product.localizedPriceString,
                            "kind": product.productCategory == .subscription ? "subscription" : "pack"])
            }
        }
        return out
    }

    private func purchase(productId: String) async -> String {
        guard let all = try? await Purchases.shared.offerings() else { return StorePolicy.failed }
        let target = all.all.values.flatMap { $0.availablePackages }.first { $0.storeProduct.productIdentifier == productId }
        guard let package = target else { return StorePolicy.failed }
        do {
            let result = try await Purchases.shared.purchase(package: package)
            return result.userCancelled ? StorePolicy.cancelled : StorePolicy.purchased
        } catch {
            switch (error as NSError).code {
            case ErrorCode.purchaseCancelledError.rawValue: return StorePolicy.cancelled
            case ErrorCode.paymentPendingError.rawValue: return StorePolicy.pending
            default: return StorePolicy.failed
            }
        }
    }

    private func restore() async -> String {
        do {
            let info = try await Purchases.shared.restorePurchases()
            // Outcome for the UI only: something came back, or nothing to restore (no change).
            let any = !info.allPurchasedProductIdentifiers.isEmpty
            return any ? StorePolicy.purchased : StorePolicy.cancelled
        } catch {
            return StorePolicy.failed
        }
    }
}
