import StoreKit
import SwiftUI

/// Opens the paywall for a feature. `then` switches the feature on if Lumen Pro unlocks from that paywall.
struct ShowPaywall {
    var open: (ProFeature, (() -> Void)?) -> Void = { _, _ in }

    func callAsFunction(_ feature: ProFeature, then unlock: (() -> Void)? = nil) {
        open(feature, unlock)
    }
}

extension EnvironmentValues {
    @Entry var showPaywall = ShowPaywall()
}

extension View {
    /// Presents the paywall for whichever feature is set, and lets gated controls below ask for it.
    func paywall(_ feature: Binding<ProFeature?>) -> some View {
        modifier(PaywallSheet(feature: feature))
    }

    /// Without Lumen Pro the control shows a Pro tag and opens the paywall instead of changing anything.
    /// `then` does what the tap would have done, once Pro unlocks from that paywall.
    func proGated(_ feature: ProFeature, badge: Bool = false, then unlock: (() -> Void)? = nil) -> some View {
        modifier(ProGate(feature: feature, badge: badge, unlock: unlock))
    }
}

private struct PaywallSheet: ViewModifier {
    @Binding var feature: ProFeature?
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        content
            .environment(\.showPaywall, ShowPaywall { shown, unlock in
                store.afterUnlock = unlock
                feature = shown
            })
            .sheet(item: $feature, onDismiss: store.paywallClosed) { shown in
                NavigationStack {
                    PaywallView(feature: shown)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { feature = nil }
                            }
                        }
                }
                #if os(macOS)
                .frame(minWidth: 440, idealWidth: 480, minHeight: 540, idealHeight: 600)
                #endif
            }
    }
}

private struct ProGate: ViewModifier {
    let feature: ProFeature
    let badge: Bool
    let unlock: (() -> Void)?
    @Environment(Store.self) private var store
    @Environment(\.showPaywall) private var showPaywall

    func body(content: Content) -> some View {
        if store.isPro {
            content
        } else {
            Group {
                if badge {
                    content
                        .allowsHitTesting(false)
                        #if os(iOS)
                        .overlay(alignment: .top) { ProTag().alignmentGuide(.top) { $0[.bottom] } }
                        #else
                        .overlay(alignment: .topTrailing) { ProTag().offset(x: 4, y: -2) }
                        #endif
                } else {
                    HStack {
                        content.allowsHitTesting(false)
                        Spacer(minLength: 0)
                        ProTag()
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { showPaywall(feature, then: unlock) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Part of Lumen Pro")
            .accessibilityAction(.default) { showPaywall(feature, then: unlock) }
        }
    }
}

struct ProTag: View {
    var body: some View {
        Text("Pro")
            .font(.caption2.weight(.bold))
            .textCase(.uppercase)
            .foregroundStyle(.tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.tint.opacity(0.18), in: Capsule())
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .accessibilityHidden(true)
    }
}

struct PaywallView: View {
    /// The feature that brought the paywall up, listed first.
    var feature: ProFeature?
    @Environment(Store.self) private var store
    @Environment(\.purchase) private var purchase

    private var lines: [ProFeature] {
        guard let feature else { return ProFeature.available }
        return [feature] + ProFeature.available.filter { $0 != feature }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 10) {
                    Image(systemName: store.isPro ? "checkmark.seal.fill" : "sparkles.tv")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(.tint)
                    Text(store.isPro ? "Unlocked. Thank you for supporting Lumen." : Self.reach)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                VStack(alignment: .leading, spacing: 12) {
                    ForEach(lines) { line in
                        Label {
                            Text(line.title)
                                .foregroundStyle(line == feature ? .primary : .secondary)
                        } icon: {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                }
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .frame(maxWidth: 460)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        // The list outgrows a form sheet, so Buy and Restore stay in view below it.
        .safeAreaInset(edge: .bottom) {
            if !store.isPro {
                actions
                    .frame(maxWidth: 460)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
        }
        .navigationTitle("Lumen Pro")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await store.loadProduct() }
    }

    #if os(macOS)
    private static let reach = "One purchase, on every Mac and iPad signed in to your Apple Account."
    #else
    private static let reach = "One purchase, on every iPad and Mac signed in to your Apple Account."
    #endif

    @ViewBuilder private var actions: some View {
        VStack(spacing: 12) {
            if let product = store.product {
                Button {
                    Task { await store.purchase { try await purchase($0) } }
                } label: {
                    Group {
                        if store.isWorking {
                            ProgressView()
                        } else {
                            Text("Buy for \(product.displayPrice)")
                        }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(store.isWorking)
            } else if store.isLoadingProduct {
                ProgressView().frame(minHeight: 50)
            } else {
                Text("The price couldn't be loaded from the App Store.")
                    .foregroundStyle(.secondary)
                Button("Try Again") { Task { await store.loadProduct() } }
                    .buttonStyle(.bordered)
            }

            Button("Restore Purchase") { Task { await store.restore() } }
                .disabled(store.isWorking)

            if let message = store.message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}
