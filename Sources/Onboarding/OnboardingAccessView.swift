import AVFAudio
import CoreMotion
import SwiftUI

/// A snapshot of iOS state. Selecting a route or starting a permission request
/// doesn't imply that it succeeded.
struct DeviceAccess: Equatable {
    let motion: CMAuthorizationStatus
    let bluetoothDevice: String?

    static var current: Self {
        DeviceAccess(motion: CMHeadphoneMotionManager.authorizationStatus(),
                     outputs: AVAudioSession.sharedInstance().currentRoute.outputs.map { ($0.portType, $0.portName) })
    }

    init(motion: CMAuthorizationStatus, outputs: [(AVAudioSession.Port, String)]) {
        self.motion = motion
        bluetoothDevice = outputs.first { type, _ in
            type == .bluetoothA2DP || type == .bluetoothHFP || type == .bluetoothLE
        }?.1
    }

    func isReady(notifications: Bool?) -> Bool {
        notifications == true && motion == .authorized && bluetoothDevice != nil
    }
}

struct DeviceAccessControls: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Binding var access: DeviceAccess
    let inSettings: Bool

    @State private var requestingMotion = false
    @State private var needsHeadphones = false
    @State private var showHeadphones = false

    var body: some View {
        VStack(spacing: inSettings ? 0 : 10) {
            Button(action: requestNotifications) {
                row("Notifications", icon: "bell", enabled: store.notificationsAuthorized == true,
                    detail: notificationDetail)
            }
            .disabled(!inSettings && store.notificationsAuthorized == true)

            if inSettings { RowDivider() }

            Button(action: requestMotion) {
                row("Motion & Fitness", icon: "figure.run", enabled: access.motion == .authorized,
                    detail: motionDetail)
            }
            .disabled(requestingMotion || (!inSettings && access.motion == .authorized))

            if inSettings { RowDivider() }

            Button { showHeadphones = true } label: {
                row("Headphones", icon: "airpods", enabled: access.bluetoothDevice != nil,
                    detail: access.bluetoothDevice ?? "Connect your AirPods")
            }
            .accessibilityValue(access.bluetoothDevice ?? "Not connected")

            if !inSettings {
                Text(AppStore.openAppNotice)
                    .font(Theme.rounded(.footnote, .medium))
                    .foregroundStyle(Theme.subText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
            }
        }
        .sheet(isPresented: $showHeadphones, onDismiss: refresh) {
            headphoneSetup
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.paper)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            refresh()
            await store.refreshNotificationState()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)) { _ in refresh() }
        .task(id: requestingMotion) {
            guard requestingMotion else { return }
            // Stop the temporary probe before handing tracking back to AppStore.
            let manager = CMHeadphoneMotionManager()
            manager.startDeviceMotionUpdates()
            defer {
                manager.stopDeviceMotionUpdates()
                requestingMotion = false
                refresh()
            }
            for _ in 0..<30 {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                if CMHeadphoneMotionManager.authorizationStatus() != .notDetermined { break }
            }
            needsHeadphones = CMHeadphoneMotionManager.authorizationStatus() == .notDetermined
        }
    }

    private var headphoneSetup: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Headphones")
                        .font(Theme.display(.title2))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done") { showHeadphones = false }
                        .font(Theme.rounded(.body, .bold))
                        .frame(minHeight: 44)
                }
                Label(access.bluetoothDevice ?? "Not connected", systemImage: "airpods")
                    .font(Theme.rounded(.headline, .semibold))
                    .foregroundStyle(access.bluetoothDevice == nil ? Theme.subText : Theme.green)
                Text("Put in your earbuds. If you haven’t paired them yet, open Settings → Bluetooth on your iPhone and select them.")
                    .fixedSize(horizontal: false, vertical: true)
                #if targetEnvironment(simulator)
                Text("Bluetooth audio requires a physical iPhone. You can skip this step in Simulator.")
                    .foregroundStyle(Theme.subText)
                    .fixedSize(horizontal: false, vertical: true)
                #else
                HStack(spacing: 12) {
                    Text("Tap the audio icon to choose your earbuds as the output.")
                        .fixedSize(horizontal: false, vertical: true)
                    AirPodsRoutePicker()
                        .frame(width: 52, height: 52)
                        .background(Theme.greenLight, in: Circle())
                }
                #endif
            }
            .padding(24)
        }
        .font(Theme.rounded(.body))
        .foregroundStyle(Theme.ink)
    }

    private func refresh() {
        access = .current
        if inSettings && !requestingMotion && access.motion == .authorized {
            store.requestDeferredMotionAccess()
        }
    }

    private var notificationDetail: String {
        switch store.notificationsAuthorized {
        case true: "Allowed"
        case false: "Tap to allow nudges in Settings"
        default: "Get gentle posture reminders"
        }
    }

    private var motionDetail: String {
        switch access.motion {
        case .authorized: "Allowed"
        case .denied: "Tap to allow Motion & Fitness in Settings"
        case .restricted: "Motion access is restricted on this iPhone"
        case .notDetermined where requestingMotion: "Waiting for motion access…"
        case .notDetermined where needsHeadphones: "Put in your AirPods and tap to retry"
        default: "Measure your head tilt"
        }
    }

    private func requestNotifications() {
        if store.notificationsAuthorized == nil {
            Task { await store.requestNotifications() }
        } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            openURL(url)
        }
    }

    private func requestMotion() {
        if access.motion == .notDetermined {
            requestingMotion = true
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }

    @ViewBuilder
    private func row(_ title: String, icon: String, enabled: Bool, detail: String) -> some View {
        if inSettings {
            RowLabel(icon: icon, tint: enabled ? Theme.green : Theme.subText, title: title, subtitle: detail) {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.subText)
            }
        } else {
            card(title, icon: icon, enabled: enabled, detail: detail)
        }
    }

    private func card(_ title: String, icon: String, enabled: Bool, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.leafInk)
                .frame(width: 38, height: 38)
                .background(Theme.greenLight.opacity(0.75), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.display(.subheadline))
                Text(detail).font(Theme.rounded(.footnote, .medium))
                    .foregroundStyle(Theme.subText)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: enabled ? "checkmark.circle.fill" : "chevron.right")
                .font(.subheadline.bold())
                .foregroundStyle(enabled ? Theme.leafInk : Theme.subText)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .strokeBorder(enabled ? Theme.green.opacity(0.45) : Theme.hairline, lineWidth: enabled ? 1.5 : 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(enabled ? "Enabled" : "Not enabled")
    }
}
