import Foundation
import Observation
import StoreKit

/// The Lumen Pro unlock. Ownership comes from StoreKit's verified entitlements each launch; nothing else is stored.
@Observable
@MainActor
final class Store {
    static let proID = "com.jeangalea.lumen.pro"

    private(set) var product: Product?
    private(set) var isPro: Bool
    private(set) var isLoadingProduct = false
    private(set) var isWorking = false
    /// Shown on the paywall after a purchase or restore that didn't unlock Pro.
    private(set) var message: String?

    @ObservationIgnored private let forcePro: Bool
    @ObservationIgnored private let listsPro: @Sendable () async -> Bool
    /// A verified purchase seen while Lumen runs. On the Mac the entitlement list can lag behind it, and a refresh
    /// in that gap mustn't take Pro away again; a refund or revocation still does.
    @ObservationIgnored private var purchased = false
    @ObservationIgnored private var updates: Task<Void, Never>?
    /// What the open paywall switches on if Pro unlocks there: the control the user tapped to bring it up.
    @ObservationIgnored var afterUnlock: (() -> Void)?

    init(forcePro: Bool = Store.launchForcesPro, listsPro: @escaping @Sendable () async -> Bool = Store.entitlementsGrantPro) {
        self.forcePro = forcePro
        self.listsPro = listsPro
        isPro = forcePro
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    await self?.note(transaction)
                }
                await self?.refreshEntitlements()
            }
        }
    }

    deinit {
        updates?.cancel()
    }

    /// `-LumenPro YES` unlocks everything in debug builds, for screenshots and tests.
    nonisolated static var launchForcesPro: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "LumenPro")
        #else
        false
        #endif
    }

    nonisolated static func grantsPro(_ result: VerificationResult<Transaction>) -> Bool {
        guard case .verified(let transaction) = result else { return false }
        return transaction.productID == proID && transaction.revocationDate == nil
    }

    func start() async {
        await refreshEntitlements()
        Task { await loadProduct() }
        if !isPro { Task { await recheck() } }
    }

    /// A purchase made on another device can take the Mac a few seconds to list, so a miss is checked again before it counts.
    private func recheck() async {
        for _ in 0..<Self.rechecks where !isPro {
            try? await Task.sleep(for: .milliseconds(500))
            await refreshEntitlements()
        }
    }

    private static let rechecks = 6

    nonisolated static func entitlementsGrantPro() async -> Bool {
        await Transaction.currentEntitlements.contains(where: grantsPro)
    }

    func refreshEntitlements() async {
        var owned = await listsPro()
        if !owned {
            // The latest transaction shows a purchase, made here or on another device, before the list catches up.
            if case .verified(let latest)? = await Transaction.latest(for: Self.proID) { note(latest) }
            owned = purchased
        }
        isPro = forcePro || owned
    }

    private func note(_ transaction: Transaction) {
        guard transaction.productID == Self.proID else { return }
        purchased = transaction.revocationDate == nil
    }

    func loadProduct() async {
        guard product == nil, !isLoadingProduct else { return }
        isLoadingProduct = true
        defer { isLoadingProduct = false }
        product = try? await Product.products(for: [Self.proID]).first
    }

    func purchase(_ buy: (Product) async throws -> Product.PurchaseResult) async {
        guard let product, !isWorking else { return }
        isWorking = true
        message = nil
        defer { isWorking = false }
        do {
            switch try await buy(product) {
            case .success(let result):
                if case .verified(let transaction) = result {
                    await transaction.finish()
                } else {
                    message = "The App Store couldn't confirm this purchase. Try Restore Purchase."
                }
                // On the Mac the entitlement list can lag a moment behind a purchase; a verified one unlocks straight away.
                if Self.grantsPro(result) {
                    purchased = true
                    isPro = true
                } else {
                    await refreshEntitlements()
                }
            case .pending:
                message = "Waiting for approval. Lumen Pro unlocks as soon as the purchase is approved."
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            message = "The purchase didn't go through. Check your connection and try again."
        }
    }

    /// Called when the paywall closes. A purchase or restore made there switches on the feature the user tapped.
    func paywallClosed() {
        let unlock = afterUnlock
        afterUnlock = nil
        if isPro { unlock?() }
    }

    func restore() async {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        defer { isWorking = false }
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            return
        } catch {
            message = "Couldn't reach the App Store. Check your connection and try again."
            return
        }
        await refreshEntitlements()
        await recheck()
        if !isPro { message = "No Lumen Pro purchase was found for this Apple Account." }
    }
}
