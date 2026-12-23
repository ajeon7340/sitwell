import SwiftUI
import UIKit

import GoogleMobileAds
import UserMessagingPlatform

@MainActor
final class SitwellAds: NSObject, ObservableObject, FullScreenContentDelegate {
    private static let expiryKey = "analyticsAdPassExpiry"
    @Published private(set) var expiresAt = UserDefaults.standard.object(forKey: expiryKey) as? Date
    @Published private(set) var canShowAds = false
    @Published private(set) var isPreparing = false
    @Published private(set) var isLoadingReward = false
    @Published private(set) var needsPrivacyOptions = false
    @Published var message: String?
    private var didStart = false
    private var activeRewardedAd: RewardedAd?

    private static let appID = Bundle.main.object(forInfoDictionaryKey: "GADApplicationIdentifier") as? String ?? ""
    private static let configuredBannerID = Bundle.main.object(forInfoDictionaryKey: "SitwellBannerAdUnitID") as? String ?? ""

    static var isBannerConfigured: Bool {
        appID.hasPrefix("ca-app-pub-") && configuredBannerID.hasPrefix("ca-app-pub-")
    }

    var bannerID: String { Self.configuredBannerID }
    private let rewardedID = Bundle.main.object(forInfoDictionaryKey: "SitwellRewardedAdUnitID") as? String ?? ""

    var hasAnalyticsPass: Bool { expiresAt.map { $0 > Date() } ?? false }

    func canViewAnalytics(with premium: PremiumStore) -> Bool {
        premium.isPremiumActive || hasAnalyticsPass
    }

    var isRewardConfigured: Bool {
        rewardedID.hasPrefix("ca-app-pub-") && Self.appID.hasPrefix("ca-app-pub-")
    }

    /// Called on foreground entry and at the expiry instant while the app is open.
    func expirePassIfNeeded() {
        guard expiresAt != nil, !hasAnalyticsPass else { return }
        expiresAt = nil
        UserDefaults.standard.removeObject(forKey: Self.expiryKey)
    }

    private func grantAnalyticsPass() {
        let now = Date()
        guard let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end else { return }
        expiresAt = midnight
        UserDefaults.standard.set(midnight, forKey: Self.expiryKey)
    }

    func prepareIfNeeded() async {
        guard !didStart, Self.isBannerConfigured || isRewardConfigured else { return }
        didStart = true
        isPreparing = true
        defer { isPreparing = false }

        let consent = ConsentInformation.shared
        do {
            try await consent.requestConsentInfoUpdate(with: RequestParameters())
            try await ConsentForm.loadAndPresentIfRequired(from: nil)
        } catch {
            // UMP can still allow requests using an existing consent decision.
        }
        needsPrivacyOptions = consent.privacyOptionsRequirementStatus == .required
        if consent.canRequestAds {
            await MobileAds.shared.start()
            canShowAds = true
        } else if !needsPrivacyOptions {
            didStart = false
        }
    }

    func showPrivacyOptions() async {
        do {
            try await ConsentForm.presentPrivacyOptionsForm(from: nil)
            if ConsentInformation.shared.canRequestAds, !canShowAds {
                await MobileAds.shared.start()
            }
            canShowAds = ConsentInformation.shared.canRequestAds
        } catch {
            message = "Ad privacy options are temporarily unavailable."
        }
    }

    func watchForAnalytics(with premium: PremiumStore) async {
        guard premium.allowsAds, isRewardConfigured, !hasAnalyticsPass, !isLoadingReward, !isPreparing,
              activeRewardedAd == nil else { return }
        isLoadingReward = true
        defer { isLoadingReward = false }

        await prepareIfNeeded()
        guard canShowAds else {
            message = "Video ads are unavailable right now. Please try again later."
            return
        }
        do {
            let ad = try await RewardedAd.load(with: rewardedID, request: Request())
            guard premium.allowsAds, canShowAds, !Task.isCancelled else { return }
            try ad.canPresent(from: nil)
            ad.fullScreenContentDelegate = self
            activeRewardedAd = ad
            ad.present(from: nil) { [weak self] in
                Task { @MainActor in self?.grantAnalyticsPass() }
            }
        } catch {
            message = "No video is available right now. Please try again later."
        }
    }

    func adDidDismissFullScreenContent(_ ad: any FullScreenPresentingAd) {
        activeRewardedAd = nil
    }

    func ad(_ ad: any FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        activeRewardedAd = nil
        message = "No video is available right now. Please try again later."
    }
}

struct TodayBannerVisible: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

struct TodayAdBanner: View {
    @EnvironmentObject private var ads: SitwellAds
    @State private var loaded = false

    var body: some View {
        if ads.canShowAds, SitwellAds.isBannerConfigured {
            VStack(spacing: 4) {
                Text("Advertisement")
                    .font(Theme.rounded(.caption2, .medium))
                    .foregroundStyle(Theme.subText)
                    .frame(maxWidth: .infinity, alignment: .leading)

                MobileAdBanner(unitID: ads.bannerID, loaded: $loaded)
                    .frame(width: 320, height: 50)
            }
            .frame(width: 320)
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .frame(height: loaded ? nil : 0, alignment: .top)
            .clipped()
            .allowsHitTesting(loaded)
            .accessibilityHidden(!loaded)
            .padding(.bottom, loaded ? 12 : 0)
            .preference(key: TodayBannerVisible.self, value: loaded)
        }
    }
}

private struct MobileAdBanner: UIViewRepresentable {
    let unitID: String
    @Binding var loaded: Bool

    func makeCoordinator() -> Coordinator { Coordinator(loaded: $loaded) }

    func makeUIView(context: Context) -> BannerView {
        let banner = BannerView(adSize: AdSizeBanner)
        banner.adUnitID = unitID
        banner.delegate = context.coordinator
        banner.load(Request())
        return banner
    }

    func updateUIView(_ view: BannerView, context: Context) {}

    final class Coordinator: NSObject, BannerViewDelegate {
        @Binding var loaded: Bool

        init(loaded: Binding<Bool>) { _loaded = loaded }

        func bannerViewDidReceiveAd(_ bannerView: BannerView) { loaded = true }
        func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: Error) {
            loaded = false
        }
    }
}
