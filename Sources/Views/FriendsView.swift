import SwiftUI

/// Friends: companions slumping
/// and straightening in near-real time. Tap a desk to nudge.
struct FriendsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var social: SocialStore
    @State private var showInvite = false
    @State private var selected: FriendProfile?

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(spacing: 12) {
                        content
                    }
                    .padding(.horizontal, Theme.screenPadding)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .refreshable { await social.refresh() }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showInvite) {
                InviteSheet().environmentObject(social)
                    .presentationDetents([.large])
            }
            .sheet(item: $selected) { friend in
                FriendDetailSheet(friend: friend)
                    .environmentObject(social)
                    .presentationDetents([.medium, .large])
            }
            // Live-ish room: re-read friends' status every 30s while this tab is showing.
            .task {
                #if DEBUG
                // Dev affordance for screenshots: SC_SHEET=invite | friend.
                switch ProcessInfo.processInfo.environment["SC_SHEET"] {
                case "invite": showInvite = true
                case "friend":
                    await social.refresh()
                    selected = social.friends.first { $0.effectiveStatus() == .slouching } ?? social.friends.first
                default: break
                }
                #endif
                while !Task.isCancelled {
                    await social.refresh()
                    try? await Task.sleep(for: .seconds(30))
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch social.availability {
        case .disabled:
            notice(icon: "person.2.badge.plus",
                   title: "Friends is off",
                   body: "Friends is optional. If you enable it, Sitwell stores a limited profile and invite-code connections in iCloud. You can delete that data again in Settings.",
                   action: "Enable Friends") {
                Task { await social.enableFriends() }
            }
        case .noAccount:
            notice(icon: "icloud.slash",
                   title: "Sign in to iCloud to add friends",
                   body: "Sitwell uses iCloud to connect you with friends. Your posture history stays on this iPhone. Only your companion, name, and live status are shared.",
                   action: "Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        case .unavailable(let why):
            notice(icon: "exclamationmark.icloud", title: "Can't reach iCloud", body: why,
                   action: "Try again") { Task { await social.start() } }
        case .checking:
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                    .tint(Theme.friend)
                Text("Checking your friend connection…")
                    .font(Theme.rounded(.subheadline, .medium))
                    .foregroundStyle(Theme.subText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 52)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Checking your friend connection")
        case .available:
            if social.friends.isEmpty {
                emptyFriends
                emptyActivityPreview
                FriendSettingsPanel(collapsedByDefault: true)
            } else {
                needsNudge
                companions
                friendActivity
                FriendSettingsPanel(collapsedByDefault: true)
            }
        }
    }

    // MARK: Friend activity

    /// A larger local feed of the nudge events this person sent or received.
    private var friendActivity: some View {
        let recentActivities = Array(social.activities.prefix(5))
        let sentCount = social.activities.filter { $0.direction == .sent }.count
        let receivedCount = social.activities.filter { $0.direction == .received }.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Activity")
                    .font(Theme.rounded(.headline, .bold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.subText)
            }

            HStack(spacing: 8) {
                activityCount("arrow.up.right", "Sent", sentCount, Theme.friend)
                activityCount("arrow.down.left", "Received", receivedCount, Theme.green)
            }

            if social.activities.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "hand.wave.fill")
                        .foregroundStyle(Theme.friend)
                        .frame(width: 34, height: 34)
                        .background(Theme.friendLight, in: Circle())
                    Text("Nudges you send or receive appear here.")
                        .font(Theme.rounded(.subheadline, .medium))
                        .foregroundStyle(Theme.subText)
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            } else {
                ForEach(recentActivities.indices, id: \.self) { index in
                    friendActivityRow(recentActivities[index])
                    if index < recentActivities.count - 1 {
                        Divider().padding(.leading, 42)
                    }
                }
            }
        }
        .cardStyle(15)
    }

    private func activityCount(_ icon: String, _ label: String, _ count: Int, _ tint: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            Text("\(count)")
                .font(Theme.rounded(.subheadline, .heavy))
                .foregroundStyle(Theme.ink)
            Text(label)
                .font(Theme.rounded(.caption, .medium))
                .foregroundStyle(Theme.subText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 38)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
    }

    private func friendActivityRow(_ activity: FriendActivity) -> some View {
        let tint: Color = activity.kind == .nudge || activity.kind == .slouch ? Theme.warn : Theme.green
        return HStack(spacing: 9) {
            Image(systemName: activity.icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(activity.title)
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(activity.detail)
                    .font(Theme.rounded(.caption))
                    .foregroundStyle(Theme.subText)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(activityTime(activity.date))
                .font(Theme.rounded(.caption2, .medium))
                .foregroundStyle(Theme.subText)
                .lineLimit(1)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(activity.title). \(activity.detail). \(activityTime(activity.date))")
    }

    private func activityTime(_ date: Date) -> String {
        guard date != .distantPast else { return "—" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    // MARK: Needs a nudge

    /// A fixed relationship action. The copy is intentionally omitted: the same button
    /// sends a corrective push for a slouch and encouragement for good posture.
    @ViewBuilder
    private var needsNudge: some View {
        if let friend = social.friends.first {
            nudgeRow(friend)
        }
    }

    private func nudgeRow(_ f: FriendProfile) -> some View {
        let status = f.effectiveStatus()
        let away = status == .away
        let slouching = status == .slouching
        let ready = social.canNudge(f)
        let cooldown = social.nudgeCooldownMinutes(f)
        return HStack(spacing: 11) {
            Image(systemName: slouching ? "hand.point.up.left.fill" : "hand.thumbsup.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(slouching ? Theme.warn : Theme.green)
                .frame(width: 38, height: 38)
                .background((slouching ? Theme.warnLight : Theme.greenLight), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(f.name)
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.ink)
                Text(away ? "Away" : (slouching ? "Needs a reset" : "Sitting tall"))
                    .font(Theme.rounded(.caption, .medium))
                    .foregroundStyle(away ? Theme.subText : (slouching ? Theme.warnText : Theme.greenText))
            }

            Spacer(minLength: 6)
            Button {
                Task { await social.nudge(f) }
            } label: {
                Text(away ? "Away" : (ready ? "Send" : "\(cooldown)m"))
                    .font(Theme.rounded(.caption, .heavy))
                    .foregroundStyle(Theme.card)
                    .frame(minWidth: 58, minHeight: 36)
                    .background(!away && ready ? Theme.friend : Theme.subText.opacity(0.72), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(away || !ready)
            .accessibilityLabel(away ? "\(f.name) is away" : "Send a posture nudge to \(f.name)")
            .accessibilityValue(away ? "Unavailable" : (ready ? "Ready" : "Available in \(cooldown) minutes"))
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(
            (slouching ? Theme.warnLight.opacity(0.42) : Theme.friendLight.opacity(0.42)),
            in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .stroke(slouching ? Theme.warn.opacity(0.28) : Theme.friend.opacity(0.20), lineWidth: 1)
        )
    }

    // MARK: Companions

    private var companions: some View {
        HStack(spacing: 14) {
            togetherCompanion(name: "You", look: store.look, pose: store.otterPose,
                              status: store.localStatus, characterOffset: 10)

            if let friend = social.friends.first {
                togetherCompanion(name: friend.name, look: friend.look, pose: friend.pose(),
                                  status: friend.effectiveStatus(), characterOffset: -10)
                    .contentShape(Rectangle())
                    .onTapGesture { selected = friend }
                    .accessibilityHint("Opens \(friend.name)'s profile.")
            }
        }
        .frame(height: 210)
    }

    private func togetherCompanion(name: String, look: OtterLook, pose: OtterPose,
                                   status: LiveStatus, characterOffset: CGFloat) -> some View {
        let tint = Theme.statusColor(status)
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        return VStack(spacing: 7) {
            CompanionScene(look: look, pose: pose, blinks: false,
                           backgroundColor: .clear)
                .saturation(status == .away ? 0.55 : 1)
                .frame(maxWidth: .infinity)
                .scaleEffect(1.10, anchor: .bottom)
                .offset(x: characterOffset)

            VStack(spacing: 6) {
                StatusPill(text: status.label, color: tint)
                Text(name)
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
            }
            .padding(.bottom, 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .background {
            shape.fill(
                LinearGradient(
                    colors: [Theme.card, Theme.companionAccent(look.species).opacity(0.10)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
        .clipShape(shape)
        .overlay(
            shape
                .stroke(status == .slouching ? Theme.warn.opacity(0.34) : Theme.hairline,
                        lineWidth: status == .slouching ? 1.5 : 1)
        )
        .shadow(color: Theme.ink.opacity(0.07), radius: 5, x: 0, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(status.label)")
    }

    private var emptyFriends: some View {
        HStack(spacing: 14) {
            togetherCompanion(name: "You", look: store.look,
                              pose: store.otterPose, status: store.localStatus,
                              characterOffset: 0)
                .frame(maxWidth: .infinity)
            invitePlaceholder
                .frame(maxWidth: .infinity)
        }
        .frame(height: 210)
    }

    private var invitePlaceholder: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        return Button { showInvite = true } label: {
            VStack(spacing: 7) {
                ZStack {
                    CompanionScene(look: OtterLook(species: .otter), pose: .upright,
                                   blinks: false, backgroundColor: .clear)
                        .saturation(0)
                        .opacity(0.14)
                        .scaleEffect(1.04, anchor: .bottom)

                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Theme.card)
                        .frame(width: 42, height: 42)
                        .background(Theme.friend, in: Circle())
                        .shadow(color: Theme.friend.opacity(0.20), radius: 4, y: 2)
                }

                Text("Add friend")
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.friend)
                    .lineLimit(1)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
            .background {
                shape.fill(
                    LinearGradient(
                        colors: [Theme.card, Theme.friendLight.opacity(0.58)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .clipShape(shape)
            .overlay(
                shape.stroke(Theme.friend.opacity(0.34),
                             style: StrokeStyle(lineWidth: 1.3, dash: [6, 5]))
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add a friend")
        .accessibilityHint("Opens friend invitation options.")
    }

    /// A lightweight preview keeps the empty state representative of the real Friends
    /// tab without pretending that sample events are the user's activity.
    private var emptyActivityPreview: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Activity")
                    .font(Theme.rounded(.headline, .bold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text("PREVIEW")
                    .font(Theme.rounded(.caption2, .heavy))
                    .tracking(0.5)
                    .foregroundStyle(Theme.friend)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.friendLight, in: Capsule())
            }

            HStack(spacing: 8) {
                activityCount("arrow.up.right", "Sent", 2, Theme.friend)
                activityCount("arrow.down.left", "Received", 2, Theme.green)
            }

            previewActivityRow("hand.point.up.left.fill", "Friend nudged you", "2m", Theme.warn)
            Divider().padding(.leading, 42)
            previewActivityRow("paperplane.fill", "You sent a nudge", "18m", Theme.friend)
            Divider().padding(.leading, 42)
            previewActivityRow("hand.thumbsup.fill", "Friend cheered you on", "1h", Theme.green)
        }
        .cardStyle(15)
    }

    private func previewActivityRow(_ icon: String, _ title: String,
                                    _ time: String, _ tint: Color) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.12), in: Circle())
            Text(title)
                .font(Theme.rounded(.subheadline, .bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(time)
                .font(Theme.rounded(.caption2, .medium))
                .foregroundStyle(Theme.subText)
        }
        .accessibilityHidden(true)
    }

    private func notice(icon: String, title: String, body: String, action: String,
                        perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Theme.friend)
            Text(title).font(Theme.rounded(.headline, .heavy)).foregroundStyle(Theme.ink)
            Text(body).font(Theme.rounded(.subheadline)).foregroundStyle(Theme.subText)
                .fixedSize(horizontal: false, vertical: true)
            Button(action, action: perform)
                .buttonStyle(QuietButtonStyle(tint: Theme.friend))
                .padding(.top, 4)
        }
        .cardStyle(18)
    }
}

/// A friend's companion with their name and current posture.
struct CompanionTile: View {
    let name: String
    let look: OtterLook
    let pose: OtterPose
    let status: LiveStatus
    let detail: String?

    private var statusColor: Color {
        switch status {
        case .good: return Theme.green
        case .slouching: return Theme.warn
        case .away: return Theme.subText
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Companions in a grid don't blink: a dozen blink timers for no one to notice.
            CompanionScene(look: look, pose: pose, blinks: false)
                .saturation(status == .away ? 0.55 : 1)
                .overlay(alignment: .topLeading) {
                    StatusPill(text: status.label, color: statusColor).padding(8)
                }
            HStack(spacing: 6) {
                Text(name)
                    .font(Theme.display(.headline))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let detail {
                    Text(detail)
                        .font(Theme.rounded(.caption2, .medium))
                        .foregroundStyle(Theme.subText)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(.white)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .stroke(status == .slouching ? Theme.warn : Theme.hairline,
                        lineWidth: status == .slouching ? 2.5 : 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(status.label)\(detail.map { ", \($0)" } ?? "")")
    }
}

// MARK: - Friend detail

struct FriendDetailSheet: View {
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) private var dismiss
    let friend: FriendProfile
    @State private var confirmRemove = false
    @State private var confirmBlock = false
    @State private var showReportReasons = false

    var body: some View {
        let status = friend.effectiveStatus()
        VStack(spacing: 16) {
            CompanionScene(look: friend.look, pose: friend.pose())
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))

            VStack(spacing: 4) {
                Text(friend.name)
                    .font(Theme.display(.title))
                    .foregroundStyle(Theme.ink)
                Text(statusLine(status))
                    .font(Theme.rounded(.subheadline, .medium))
                    .foregroundStyle(status == .slouching ? Theme.warn : Theme.subText)
            }

            HStack {
                stat("\(friend.goodMinutesToday)m", "Good today")
                stat("\(friend.streak)", "Day streak")
            }
            .cardStyle(12)

            Button {
                Task { await social.nudge(friend); dismiss() }
            } label: {
                if status == .away {
                    Label("Away", systemImage: "moon.zzz.fill")
                } else if !social.canNudge(friend) {
                    Text("Nudge in \(social.nudgeCooldownMinutes(friend)) min")
                } else if status == .slouching {
                    Label("Send posture nudge", systemImage: "hand.point.up.left.fill")
                } else {
                    Label("Send posture nudge", systemImage: "hand.thumbsup.fill")
                }
            }
            .buttonStyle(ChunkyButtonStyle(tint: status != .away && social.canNudge(friend) ? Theme.friend : Theme.subText,
                                           edge: status != .away && social.canNudge(friend) ? Theme.friendEdge : Theme.ink.opacity(0.5)))
            .disabled(status == .away || !social.canNudge(friend))

            VStack(spacing: 12) {
                Button("Remove friend") { confirmRemove = true }
                Button("Block friend", role: .destructive) { confirmBlock = true }
                Button("Report friend", role: .destructive) { showReportReasons = true }
            }
            .font(Theme.rounded(.footnote, .semibold))
            .foregroundStyle(Theme.danger)
            Spacer(minLength: 0)
        }
        .padding(20)
        .background(AppBackground())
        .confirmationDialog("Remove \(friend.name)?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { social.remove(friend); dismiss() }
        } message: {
            Text("They will leave your Friends list. Use Block if you do not want this connection to return.")
        }
        .confirmationDialog("Block \(friend.name)?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block", role: .destructive) {
                Task { await social.block(friend); dismiss() }
            }
        } message: {
            Text("You will no longer see each other's status or receive nudges. This also removes the connection.")
        }
        .confirmationDialog("Report \(friend.name)", isPresented: $showReportReasons, titleVisibility: .visible) {
            ForEach(FriendReportReason.allCases) { reason in
                Button(reason.label, role: .destructive) {
                    Task { await social.report(friend, reason: reason); dismiss() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Choose a reason. Sending a report also blocks this friend.")
        }
    }

    private func statusLine(_ status: LiveStatus) -> String {
        switch status {
        case .good: return "Sitting tall right now"
        case .slouching: return "Slouching right now. A nudge might help."
        case .away: return "Away from their desk"
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(Theme.display(.title2)).foregroundStyle(Theme.ink)
            Text(label).font(Theme.rounded(.caption2, .medium)).foregroundStyle(Theme.subText)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Invite

struct InviteSheet: View {
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) private var dismiss
    @State private var codeDraft = ""
    @State private var joining = false
    @State private var error: String?
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Your invite code")
                            .font(Theme.rounded(.subheadline, .bold))
                            .foregroundStyle(Theme.subText)
                        // Monospaced so 2/Z, 5/S and 8/B never get mixed up:
                        // codes get read aloud and retyped.
                        Text(spaced(social.myCode))
                            .font(.system(.largeTitle, design: .monospaced).weight(.heavy))
                            .foregroundStyle(Theme.ink)
                            .textSelection(.enabled)
                            .accessibilityLabel("Code \(social.myCode.map(String.init).joined(separator: " "))")
                        ShareLink(item: social.inviteURL, subject: Text("Sit with me on Sitwell"),
                                  message: Text(social.inviteMessage)) {
                            Label("Share invite", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(ChunkyButtonStyle(tint: Theme.friend, edge: Theme.friendEdge))
                        Button {
                            UIPasteboard.general.string = social.myCode
                            copied = true
                            Haptics.tap()
                        } label: {
                            Label(copied ? "Code copied" : "Copy code", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(QuietButtonStyle())
                    }
                    .cardStyle(18)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Have a friend's code?")
                            .font(Theme.rounded(.headline, .heavy))
                            .foregroundStyle(Theme.ink)
                        TextField("6-character code", text: $codeDraft)
                            .font(.system(.title2, design: .monospaced).weight(.bold))
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .padding(12)
                            .background(Theme.paper, in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
                            .onChange(of: codeDraft) { _, _ in error = nil }
                            .submitLabel(.join)
                            .onSubmit(join)
                        if let error {
                            Label(error, systemImage: "exclamationmark.circle.fill")
                                .font(Theme.rounded(.footnote, .semibold))
                                .foregroundStyle(Theme.danger)
                        }
                        Button(action: join) {
                            if joining { ProgressView().tint(.white) } else { Text("Add friend") }
                        }
                        .buttonStyle(ChunkyButtonStyle())
                        .disabled(joining || InviteCode.normalize(codeDraft) == nil)
                        .opacity(InviteCode.normalize(codeDraft) == nil ? 0.5 : 1)
                    }
                    .cardStyle(18)

                    Label("Friends see your companion, name, live posture, minutes today, and streak. Your history and settings stay on this iPhone.",
                          systemImage: "lock.fill")
                        .font(Theme.rounded(.footnote))
                        .foregroundStyle(Theme.subText)
                }
                .padding(20)
            }
            .background(AppBackground())
            .navigationTitle("Invite a friend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.bold() }
            }
        }
    }

    private func spaced(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }

    private func join() {
        guard !joining, InviteCode.normalize(codeDraft) != nil else { return }
        joining = true
        Task {
            do {
                let friend = try await social.join(code: codeDraft)
                social.toast = "You're sitting with \(friend.name)"
                dismiss()
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? "Couldn't join. Check your connection and try again."
            }
            joining = false
        }
    }
}

/// Confirms an incoming sitwell://join link before joining.
struct JoinSheet: View {
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) private var dismiss
    let code: String
    @State private var joining = false
    @State private var error: String?
    /// Who the link belongs to, fetched first so the question names a person, not a code.
    @State private var host: FriendProfile?

    var body: some View {
        VStack(spacing: 16) {
            Group {
                if let host {
                    OtterHeadView(avatar: host.look.avatar)
                        .padding(6)
                } else {
                    Image(systemName: "person.2.fill")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.friend)
                }
            }
            .frame(width: 72, height: 72)
            .background(Theme.friendLight, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            Text(host.map { "Add \($0.name) as a friend?" } ?? "Add this friend?")
                .font(Theme.display(.title))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            Text("You'll see each other's posture and can send nudges. Either of you can leave anytime.")
                .font(Theme.rounded(.subheadline))
                .foregroundStyle(Theme.subText)
                .multilineTextAlignment(.center)
            if let error {
                Text(error).font(Theme.rounded(.footnote, .semibold)).foregroundStyle(Theme.danger)
                    .multilineTextAlignment(.center)
            }
            Button {
                joining = true
                Task {
                    do {
                        let f = try await social.join(code: code)
                        social.toast = "You're sitting with \(f.name)"
                        dismiss()
                    } catch {
                        self.error = (error as? LocalizedError)?.errorDescription ?? "Couldn't join. Check your connection and try again."
                    }
                    joining = false
                }
            } label: {
                if joining { ProgressView().tint(.white) } else { Text("Add friend") }
            }
            .buttonStyle(ChunkyButtonStyle(tint: Theme.friend, edge: Theme.friendEdge))
            .disabled(joining)
            Button("Not now") { dismiss() }
                .font(Theme.rounded(.subheadline, .semibold))
                .foregroundStyle(Theme.subText)
        }
        .padding(24)
        .frame(maxHeight: .infinity)
        .background(AppBackground())
        .task { host = await social.preview(code: code) }
    }
}
