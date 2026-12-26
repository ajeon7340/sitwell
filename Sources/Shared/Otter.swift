import SwiftUI
import UIKit

// All three companions share a canvas. tools/companion-art/render.cjs draws the
// otter and fox on the same ground line as the original turtle.

// MARK: - Character

/// Who your companion is.
enum Species: String, Codable, CaseIterable, Identifiable {
    case turtle, otter, fox

    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    /// Turtle is Sitwell's included companion; the other illustrated rigs are a Premium
    /// cosmetic benefit and must not be selectable without an active entitlement.
    var requiresPremium: Bool { self != .turtle }
}

/// Everything needed to draw a companion (today, just which one it is).
struct Avatar: Hashable {
    var species: Species = .turtle

    /// Sprite asset prefix: Otter…, Fox…, Turtle….
    var spritePrefix: String { species.name }
    var headImage: String { "\(species.name)Head" }
}

// MARK: - Look (what syncs to friends)

/// The companion selected locally and shared with friends and Live Activities.
struct OtterLook: Codable, Hashable {
    var species: Species
    var avatar: Avatar { Avatar(species: species) }

    init(species: Species = .turtle) {
        self.species = species
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        species = (try? values.decodeIfPresent(Species.self, forKey: .species)) ?? .turtle
    }
}

// MARK: - Pose

/// How the otter is standing, mirroring the wearer's posture.
enum OtterPose: Hashable {
    case upright
    /// Forward-head amount, 0 (barely past the threshold) … 1 (full text-neck).
    case slouch(Double)
    /// Sideways lean: -1 left, +1 right.
    case lean(Int)
    /// Not tracking: eyes closed.
    case resting

    /// 0 aligned … 1 forward head (drives effect placement).
    var forward: Double {
        switch self {
        case .upright: return 0
        case .slouch(let a): return min(1, max(0, a))
        case .lean: return 0.15
        case .resting: return 0
        }
    }

    var isSlouching: Bool {
        switch self {
        case .slouch, .lean: return true
        default: return false
        }
    }

    /// Continuous 0...1 posture amount used to blend adjacent frames.
    var postureProgress: Double {
        switch self {
        case .slouch(let amount): return min(1, max(0, amount))
        case .lean: return 0.24
        default: return 0
        }
    }
}

// MARK: - Actions

/// A short one-off animation that takes over from the good-posture idle.
enum OtterAction: String, Hashable {
    case stretch, wake, sleep

    var state: String {
        switch self {
        case .stretch: return "Stretch"
        case .wake, .sleep: return "Wake"
        }
    }
    var frames: Int { self == .stretch ? 16 : 48 }
    /// Seconds per frame for the authored action sheets.
    var frameDuration: Double {
        switch self {
        case .stretch: return 0.145
        case .wake, .sleep: return 0.04
        }
    }
    /// Falling asleep reuses the authored wake-up sequence in reverse, so it has the
    /// exact same character geometry at both ends instead of a separate abrupt cut.
    var playsInReverse: Bool { self == .sleep }
    var duration: Double { Double(frames) * frameDuration }

    static func wakeFrame(forPostureFrame frame: Int) -> Int {
        OtterAction.wake.frames - 1 + (frame + 1) / 2
    }

    func frameIndex(at elapsed: TimeInterval) -> Int {
        // Date arithmetic can place an exact frame boundary a fraction of a
        // microsecond early when a wake or sleep transition reverses.
        let step = min(frames - 1, Int(floor((elapsed + 0.000_001) / frameDuration)))
        return playsInReverse ? frames - 1 - step : max(0, step)
    }
}

// MARK: - Sprites

/// Shared 400:360 logical canvas with a feet pivot at x 232 and a baseline at y 352.
enum OtterSprite {
    static let aspect: CGFloat = 400.0 / 360.0          // width / height
    static let feetX: CGFloat = 232.0 / 400.0           // fraction of width
    static let soles: CGFloat = 352.0 / 360.0           // fraction of height
    /// The original turtle drawings set the length of each cycle. Fox and
    /// otter have two additional drawings between consecutive keys.
    static let idleDurations: [Double] = Array(repeating: 0.15, count: 20)
    /// Sleeping uses each species' own curled-up Sleep sheet. Ping-ponging the authored
    /// frames avoids the visible snap from the last breathing drawing back to frame zero.
    static let sleepFrames = 16
    static let sleepFrameDuration = 0.19
    static let sleepSequence: [Int] = Array(0..<sleepFrames) + Array((1..<(sleepFrames - 1)).reversed())
    /// A recovery never jumps straight from a slouch to the first stretch drawing.  Move
    /// through the same posture drawings at a fixed cadence, whatever the depth was.
    /// The zero-th stretch drawing is pixel-aligned with Posture0.
    static let recoveryFrameRate = 36.0
    static func recoverySettleDuration(for progress: Double) -> Double {
        let drawingSteps = max(1, Int((min(1, max(0, progress)) * 47).rounded()))
        return max(0.18, Double(drawingSteps) / recoveryFrameRate)
    }
    static let idleCycle = idleDurations.reduce(0, +)
    static let walkFPS = 8.0
    static let walkFrames = 6

    static let postureFrames = 48

    static func samplesPerKey(_ species: Species) -> Int {
        species == .turtle ? 1 : 3
    }

    static func idleCount(_ species: Species) -> Int {
        idleDurations.count * samplesPerKey(species)
    }

    static func stretchCount(_ species: Species) -> Int {
        // Both ends of this non-looping gesture are neutral.
        (OtterAction.stretch.frames - 1) * samplesPerKey(species) + 1
    }

    static func stretchFrame(at elapsed: TimeInterval, species: Species) -> Int {
        let count = stretchCount(species)
        let progress = max(0, elapsed) / OtterAction.stretch.duration
        return min(count - 1, Int(progress * Double(count)))
    }

    // Fox and otter have ground contact baked into each of the 48 drawings.
    // Turtle uses its original 16 drawings, each held for three ticks.
    private static let turtleBaselines: [CGFloat] = [
        319,319,319,319,321,324,325,329,340,343,343,344,350,350,350,335
    ]

    static func wakeOffset(_ species: Species, frame: Int) -> CGFloat {
        guard species == .turtle, turtleBaselines.indices.contains(frame / 3),
              let upright = turtleBaselines.last else { return 0 }
        return (upright - turtleBaselines[frame / 3]) / 360
    }

    static func postureFrame(afterWakeFrame frame: Int) -> Int {
        min(postureFrames - 1, (frame - (OtterAction.wake.frames - 1)) * 2)
    }

    static func name(_ avatar: Avatar, _ state: String, _ i: Int) -> String {
        let prefix = avatar.spritePrefix
        if state == "Wake" {
            if i >= OtterAction.wake.frames {
                return name(avatar, "Posture", postureFrame(afterWakeFrame: i))
            }
            if avatar.species != .turtle { return "\(prefix)CompanionWake\(i)" }
            return "\(prefix)Wake\(min(15, i / 3))"
        }
        if avatar.species == .otter, state == "Posture", i > 25 {
            return "OtterForwardLean\(i)"
        }
        return "\(prefix)\(state)\(i)"
    }

    private static let rasterCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        // Bound residency while keeping posture (48), idle (60), and a
        // full wake (48) or stretch (46) together for the active character.
        cache.countLimit = 176
        return cache
    }()
    private static let postureWarmQueue = DispatchQueue(label: "sitwell.posture-image-warmup",
                                                        qos: .userInitiated)
    private static var warmingPosturePrefixes = Set<String>()
    private static var warmingStatePrefixes = Set<String>()

    /// Keep rendered posture images resident. Re-loading transparent PNG assets as the
    /// pose changes can briefly reveal the background on a physical device.
    static func cachedRaster(named name: String) -> UIImage? {
        let key = name as NSString
        if let image = rasterCache.object(forKey: key) { return image }
        guard let image = UIImage(named: name) else { return nil }
        // This is only the rare race before background prewarming completes.  Decode the
        // fallback before returning it so even that first draw never swaps in a blank
        // transparent layer on the next display pass.
        let decoded: UIImage
        if image.size.width > 480 {
            // The restored source sheet is 800px wide. Cache at the same
            // raster size as the other companions to keep playback memory stable.
            decoded = image.preparingThumbnail(of: CGSize(width: 480, height: 432))
                ?? image.preparingForDisplay() ?? image
        } else {
            decoded = image.preparingForDisplay() ?? image
        }
        rasterCache.setObject(decoded, forKey: key)
        return decoded
    }

    /// Queue neighboring frames for decoding, but never do asset I/O on the main actor.
    /// Calling `UIImage(named:)` here used to hitch precisely when the wearer moved
    /// quickly through a not-yet-decoded posture frame.
    static func primePostureFrames(for avatar: Avatar, around index: Int) {
        let last = postureFrames - 1
        let names = (max(0, index - 1)...min(last, index + 1)).map {
            name(avatar, "Posture", $0)
        }
        let missing = names.filter { rasterCache.object(forKey: $0 as NSString) == nil }
        guard !missing.isEmpty else { return }
        postureWarmQueue.async {
            for name in missing {
                _ = self.cachedRaster(named: name)
            }
        }
    }

    /// Decode the full posture sequence away from the main thread after the companion is
    /// visible. This prevents the white asset-catalog placeholder that could flash during
    /// a fast sensor jump before a neighboring image had been drawn once.
    static func warmPostureFrames(for avatar: Avatar) {
        let prefix = avatar.spritePrefix
        postureWarmQueue.async {
            guard warmingPosturePrefixes.insert(prefix).inserted else { return }
            defer { warmingPosturePrefixes.remove(prefix) }
            for i in 0..<postureFrames {
                let name = name(avatar, "Posture", i)
                _ = cachedRaster(named: name)
            }
        }
    }

    /// Idle is the first animation most people see. Decode it beside the posture art so
    /// its first breathing loop cannot stutter while UIKit lazily inflates each PNG.
    static func warmIdleFrames(for avatar: Avatar) {
        let prefix = "\(avatar.spritePrefix)-idle"
        postureWarmQueue.async {
            guard warmingStatePrefixes.insert(prefix).inserted else { return }
            defer { warmingStatePrefixes.remove(prefix) }
            for i in 0..<idleCount(avatar.species) {
                let name = name(avatar, "Idle", i)
                _ = cachedRaster(named: name)
            }
        }
    }

    /// A recovery stretch is a one-off gesture, so it has no second loop in which to
    /// hide lazy PNG decoding. Prepare its full sequence beside the idle frames.
    static func warmActionFrames(for avatar: Avatar, action: OtterAction) {
        let prefix = "\(avatar.spritePrefix)-\(action.rawValue)"
        postureWarmQueue.async {
            guard warmingStatePrefixes.insert(prefix).inserted else { return }
            defer { warmingStatePrefixes.remove(prefix) }
            let count = action == .stretch ? stretchCount(avatar.species) : action.frames
            for i in 0..<count {
                let name = name(avatar, action.state, i)
                _ = cachedRaster(named: name)
            }
        }
    }

    static func idleFrame(at t: TimeInterval, species: Species = .turtle) -> Int {
        let count = idleCount(species)
        let elapsed = max(0, t) + 0.000_001
        return Int(elapsed * Double(count) / idleCycle) % count
    }

    static func sleepFrame(at t: TimeInterval) -> Int {
        let cycle = Double(sleepSequence.count) * sleepFrameDuration
        let position = (max(0, t) + 0.000_001).truncatingRemainder(dividingBy: cycle)
        let index = min(sleepSequence.count - 1, max(0, Int(position / sleepFrameDuration)))
        return sleepSequence[index]
    }
}

// MARK: - View

/// Your companion, drawn from its sprite frames: a species-specific idle, a walk,
/// a curled sleeping breath loop, a continuously blended forward-head progression, and a
/// recovery stretch. Fills a 400:360 frame; feet at `OtterSprite.feetX` / `.soles`.
struct OtterView: View {
    var avatar = Avatar()
    var pose: OtterPose = .upright
    /// Plays the idle loop. Off for widgets and grids of small rooms.
    var blinks: Bool = true
    /// Plays the walk cycle (while the room moves the otter to a new spot).
    var walking: Bool = false
    var facingLeft: Bool = false
    /// A one-off stretch that started at `actionStart` (ignored while walking).
    var action: OtterAction? = nil
    var actionStart: Date = .distantPast
    /// Forward posture captured at the instant the wearer recovered, retained while the
    /// sensor settles so the reverse motion begins from the visible drawing on screen.
    var recoveryStartProgress: Double = 0
    /// Seconds into the idle loop to start at, so companions side by side don't move in step.
    var idlePhase: TimeInterval = 0
    /// Off where the companion only idles, to keep posture drawings out of the image cache.
    var warmsPosture = true
    @State private var neutralIdleStart = Date()
    @State private var sleepStart = Date()

    var body: some View {
        Group {
            if walking {
                let samples = OtterSprite.samplesPerKey(avatar.species)
                let fps = OtterSprite.walkFPS * Double(samples)
                TimelineView(.periodic(from: .now, by: 1 / fps)) { ctx in
                    let i = Int(ctx.date.timeIntervalSinceReferenceDate * fps) % (OtterSprite.walkFrames * samples)
                    frame(OtterSprite.name(avatar, "Walk", i))
                }
            } else if action == .stretch, blinks {
                recoveryStretch
            } else if let action, blinks {
                TimelineView(.periodic(from: actionStart, by: action.frameDuration)) { ctx in
                    // Clamp at the final drawing instead of wrapping to frame zero
                    // if the cleanup task lands a rendering tick late.
                    let i = action.frameIndex(at: ctx.date.timeIntervalSince(actionStart))
                    frame(OtterSprite.name(avatar, action.state, i),
                          offset: OtterSprite.wakeOffset(avatar.species, frame: i))
                }
            } else if case .upright = pose, blinks {
                neutralIdle
            } else if case .resting = pose, blinks {
                TimelineView(.periodic(from: sleepStart, by: OtterSprite.sleepFrameDuration)) { ctx in
                    let elapsed = max(0, ctx.date.timeIntervalSince(sleepStart))
                    frame(OtterSprite.name(avatar, "Sleep", OtterSprite.sleepFrame(at: elapsed)),
                          offset: OtterSprite.wakeOffset(avatar.species, frame: 0))
                }
            } else if pose.isSlouching {
                postureFrames
            } else {
                frame(staticFrame, offset: pose == .resting ? OtterSprite.wakeOffset(avatar.species, frame: 0) : 0)
            }
        }
        .rotationEffect(.degrees(leanDegrees), anchor: UnitPoint(x: OtterSprite.feetX, y: OtterSprite.soles))
        // Reflect the side-lean drawing so left and right use the same character.
        .scaleEffect(x: horizontalScale, anchor: UnitPoint(x: OtterSprite.feetX, y: 0.5))
        // Do not implicitly animate a raster swap. SwiftUI otherwise keeps old and new
        // 800px sprites alive during every sensor update, which drops frames and looks
        // like flicker. The 48 hand-drawn posture frames provide the motion themselves.
        .animation(.smooth(duration: 0.3, extraBounce: 0), value: leanDegrees)
        .aspectRatio(OtterSprite.aspect, contentMode: .fit)
        .accessibilityHidden(true)
        .task(id: avatar.species) {
            OtterSprite.warmIdleFrames(for: avatar)
            if warmsPosture { OtterSprite.warmPostureFrames(for: avatar) }
        }
        .onChange(of: pose) { _, newPose in
            if case .upright = newPose { neutralIdleStart = .now }
            if case .resting = newPose { sleepStart = .now }
        }
        .onChange(of: action) { oldAction, newAction in
            // Start the idle loop after Wake finishes. Otherwise the hidden idle timer
            // advances under the wake drawing and can reveal a mid-loop frame at the
            // exact moment the companion should settle into Idle0.
            if newAction == .stretch {
                OtterSprite.warmActionFrames(for: avatar, action: .stretch)
            }
            if newAction == .wake {
                neutralIdleStart = actionStart.addingTimeInterval(OtterAction.wake.duration)
            } else if oldAction == .wake || oldAction == .stretch, newAction == nil {
                neutralIdleStart = .now
            } else if oldAction == .sleep, newAction == nil {
                sleepStart = .now
            }
        }
    }

    private var staticFrame: String {
        switch pose {
        case .upright: return OtterSprite.name(avatar, "Posture", 0)
        case .resting: return OtterSprite.name(avatar, "Sleep", 0)
        case .slouch, .lean: return OtterSprite.name(avatar, "Posture", 0)
        }
    }

    private var leanDegrees: Double {
        if case .lean(let d) = pose { return d < 0 ? -5 : 5 }
        return 0
    }

    private var horizontalScale: CGFloat {
        let facingScale: CGFloat = facingLeft ? -1 : 1
        guard case .lean(let direction) = pose else { return facingScale }
        let leanScale: CGFloat = direction < 0 ? -1 : 1
        return facingScale * leanScale
    }

    /// Show exactly one dense posture frame at a time.  Cross-fading two transparent
    /// raster sprites made their anti-aliased edges alternately reveal the background on
    /// a physical device, which looked like blinking. At 48 poses the adjacent drawings
    /// differ by less than a degree, so a single opaque frame is both smoother-looking
    /// and stable.
    private var postureFrames: some View {
        postureFrame(progress: pose.postureProgress)
    }

    /// The good-posture idle uses the complete authored species sheet. Idle0 shares the
    /// posture sheet's canvas, scale, and feet baseline so a wake/recovery transition can
    /// settle into the first idle drawing without a size or anchor jump.
    private var neutralIdle: some View {
        TimelineView(.periodic(from: neutralIdleStart, by: 1 / 20)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(neutralIdleStart)) + idlePhase
            frame(OtterSprite.name(avatar, "Idle", OtterSprite.idleFrame(at: elapsed, species: avatar.species)))
        }
    }

    /// Shared by live slouching and the short recovery bridge before a stretch.
    private func postureFrame(progress: Double) -> some View {
        let count = OtterSprite.postureFrames
        let position = min(1, max(0, progress)) * Double(count - 1)
        let index = min(count - 1, max(0, Int(position.rounded())))
        let _ = OtterSprite.primePostureFrames(for: avatar, around: index)
        return frame(OtterSprite.name(avatar, "Posture", index))
    }

    /// Reverse through the same posture drawings the wearer just saw, then begin the
    /// authored stretch.  This is deliberately a single opaque sprite at a time: alpha
    /// crossfades made the hand-painted anti-aliased edges flicker on device.
    private var recoveryStretch: some View {
        let settleDuration = OtterSprite.recoverySettleDuration(for: recoveryStartProgress)
        return TimelineView(.periodic(from: actionStart, by: 1 / OtterSprite.recoveryFrameRate)) { ctx in
            let elapsed = max(0, ctx.date.timeIntervalSince(actionStart))
            if elapsed < settleDuration {
                let t = elapsed / settleDuration
                postureFrame(progress: recoveryStartProgress * (1 - t))
            } else {
                let stretchElapsed = elapsed - settleDuration
                let index = OtterSprite.stretchFrame(at: stretchElapsed, species: avatar.species)
                frame(OtterSprite.name(avatar, OtterAction.stretch.state, index))
            }
        }
    }

    private func frame(_ name: String, offset: CGFloat = 0) -> some View {
        // Keep one UIKit image layer alive while its contents change.  A SwiftUI Image
        // swap can briefly create a transparent replacement layer even with decoded
        // assets; that was the remaining one-frame flash around the 10° pose boundary.
        SpriteRasterView(image: OtterSprite.cachedRaster(named: name))
            .aspectRatio(OtterSprite.aspect, contentMode: .fit)
            .visualEffect { content, geometry in
                content.offset(y: geometry.size.height * offset)
            }
    }
}

/// A stable raster layer for hand-painted sprite frames.  `UIImageView.image` changes
/// synchronously in-place, so Core Animation never crossfades through an empty layer.
private struct SpriteRasterView: UIViewRepresentable {
    let image: UIImage?

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFit
        view.backgroundColor = .clear
        view.isOpaque = false
        view.layer.actions = ["contents": NSNull(), "opacity": NSNull()]
        return view
    }

    func updateUIView(_ view: UIImageView, context: Context) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.image = image
        CATransaction.commit()
    }

    /// UIImageView otherwise advertises the source PNG's 800×720 pixel canvas as its
    /// intrinsic SwiftUI size.  Fit to the proposed hero area instead, exactly like the
    /// old resizable Image did.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
        let aspect = OtterSprite.aspect
        switch (proposal.width, proposal.height) {
        case let (width?, height?):
            let fittedWidth = min(width, height * aspect)
            return CGSize(width: fittedWidth, height: fittedWidth / aspect)
        case let (width?, nil):
            return CGSize(width: width, height: width / aspect)
        case let (nil, height?):
            return CGSize(width: height * aspect, height: height)
        case (nil, nil):
            return CGSize(width: 400, height: 360)
        }
    }
}

/// Just the head, for chips, rows, and the Dynamic Island.
struct OtterHeadView: View {
    var avatar = Avatar()
    var sleeping: Bool = false
    /// The large Settings profile crops around the turtle's face instead of its body.
    var centersTurtleFace: Bool = false
    /// Companion selector tiles show the wider turtle while keeping its visual body
    /// centered inside the same slot used by the otter and fox.
    var centersTurtleBody: Bool = false

    // TurtleHead reaches the source canvas edges, so give every small profile slot
    // breathing room. The turtle gets a little more inset than the other companions.
    private var headInset: CGFloat {
        switch avatar.species {
        // The turtle source reaches the right and bottom edges of its 192px head
        // canvas. A larger inset keeps the shell and feet clear of circular/profile
        // clipping masks at small sizes.
        case .turtle: return 0
        case .otter, .fox: return 3
        }
    }

    @ViewBuilder
    var body: some View {
        if avatar.species == .turtle {
            // Crop the current idle sprite so the profile uses the same turtle as Today.
            GeometryReader { geometry in
                Image(OtterSprite.name(avatar, "Idle", 0))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    // A wider upper-body crop keeps the head and shell comfortably
                    // inside both the profile circle and the small selector tile.
                    .frame(width: geometry.size.width * 1.38,
                           height: geometry.size.height * 1.24)
                    .offset(x: -geometry.size.width * turtleHorizontalOffset,
                            y: geometry.size.height * 0.11)
            }
            .clipped()
            .saturation(sleeping ? 0.6 : 1)
            .opacity(sleeping ? 0.85 : 1)
            .accessibilityHidden(true)
        } else {
            Image(avatar.headImage)
                .resizable()
                .aspectRatio(1, contentMode: .fit)
                .padding(headInset)
                .saturation(sleeping ? 0.6 : 1)
                .opacity(sleeping ? 0.85 : 1)
                .accessibilityHidden(true)
        }
    }

    private var turtleHorizontalOffset: CGFloat {
        if centersTurtleFace { return 0.28 }
        if centersTurtleBody { return 0.19 }
        return 0.07
    }
}
