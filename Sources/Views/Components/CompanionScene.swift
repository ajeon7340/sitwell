import SwiftUI

struct CompanionScene: View, Equatable {
    let look: OtterLook
    let pose: OtterPose
    var blinks = true
    /// A recovery stretch originated by live posture sensing; played once by the store.
    var recoveryStretchStart: Date?
    /// Posture level held at recovery so the scene can first return to neutral.
    var recoveryStartProgress: Double = 0
    /// The companion rises from its actual sleeping pose before returning to tracking.
    var connectionWakeStart: Date?
    /// The same authored wake-up sequence plays in reverse before resting.
    var connectionSleepStart: Date?
    /// The untracked companion strolls until it is time to sleep.
    var walking = false
    /// A speech bubble is visible. Keep the current posture drawing, but give the
    /// companion a tiny conversational bounce so it feels like the words are theirs.
    var speaking = false
    /// Moves only the authored sprite, preserving the card surface and overlays.
    var characterVerticalOffset: CGFloat = 0
    var characterWidthFraction: CGFloat = 0.64
    var characterHeightFraction: CGFloat = 0.91
    /// Strips at the top and bottom edge that hold overlaid labels. With
    /// `fillsContainer`, the companion is fitted between them.
    var topClearance: CGFloat = 0
    var bottomClearance: CGFloat = 0
    /// Home owns an explicit responsive height and should fill the full card width.
    /// Compact tiles keep the authored 1.25 aspect ratio to derive their own height.
    var fillsContainer = false
    /// Tiles can own a distinct surface instead of visually merging into the page.
    var backgroundColor: Color = Theme.paper

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The dashboard receives several non-visual store updates per second.  If none of
    /// these inputs changed, preserve the already-rendered high-resolution sprite rather
    /// than asking SwiftUI to diff the complete scene again.
    static func == (lhs: CompanionScene, rhs: CompanionScene) -> Bool {
        lhs.look == rhs.look &&
        lhs.pose == rhs.pose &&
        lhs.blinks == rhs.blinks &&
        lhs.recoveryStretchStart == rhs.recoveryStretchStart &&
        lhs.recoveryStartProgress == rhs.recoveryStartProgress &&
        lhs.connectionWakeStart == rhs.connectionWakeStart &&
        lhs.connectionSleepStart == rhs.connectionSleepStart &&
        lhs.walking == rhs.walking &&
        lhs.speaking == rhs.speaking &&
        lhs.characterVerticalOffset == rhs.characterVerticalOffset &&
        lhs.characterWidthFraction == rhs.characterWidthFraction &&
        lhs.characterHeightFraction == rhs.characterHeightFraction &&
        lhs.topClearance == rhs.topClearance &&
        lhs.bottomClearance == rhs.bottomClearance &&
        lhs.fillsContainer == rhs.fillsContainer &&
        lhs.backgroundColor == rhs.backgroundColor
    }

    var body: some View {
        Group {
            if fillsContainer {
                sceneCanvas.background(Meadow())
            } else {
                sceneCanvas.aspectRatio(1.25, contentMode: .fit)
            }
        }
        .background(backgroundColor)
    }

    private var sceneCanvas: some View {
        GeometryReader { geometry in
            let width = geometry.size.width * characterWidthFraction
            let placement = Self.placement(
                containerHeight: geometry.size.height,
                preferredHeight: min(width / OtterSprite.aspect, geometry.size.height * characterHeightFraction),
                topClearance: topClearance, bottomClearance: bottomClearance)
            let fittedHeight = placement.height
            sprite
                .frame(width: width, height: fillsContainer ? fittedHeight : geometry.size.height * 0.84)
                .background(alignment: .bottom) {
                    if fillsContainer {
                        Ellipse().fill(Theme.ink.opacity(0.15))
                            .frame(width: fittedHeight * 0.55, height: fittedHeight * 0.052)
                            .padding(.bottom, fittedHeight * 0.041)
                    }
                }
                .offset(y: characterVerticalOffset + (fillsContainer ? placement.offset : 0))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: fillsContainer ? .center : .bottom)
        }
    }

    /// Height of the sprite image and its vertical offset from the container's centre.
    static func placement(containerHeight: CGFloat, preferredHeight: CGFloat,
                          topClearance: CGFloat, bottomClearance: CGFloat) -> (height: CGFloat, offset: CGFloat) {
        let room = max(0, containerHeight - topClearance - bottomClearance)
        let height = min(preferredHeight, room)
        // The visible soles are about 93% down the image. Keep them on the
        // clearing, unless that would push the image into a label strip.
        let grounded = containerHeight * 0.84 - height * 0.93
        let top = min(max(grounded, topClearance), containerHeight - bottomClearance - height)
        return (height, top + height / 2 - containerHeight / 2)
    }

    private var sprite: some View {
        let action: OtterAction? = connectionSleepStart != nil ? .sleep :
            (connectionWakeStart != nil ? .wake :
                (recoveryStretchStart != nil ? .stretch : nil))
        let companion = OtterView(avatar: look.avatar, pose: pose, blinks: blinks && !reduceMotion,
                                  walking: walking,
                                  action: action,
                                  actionStart: connectionSleepStart ?? connectionWakeStart ?? recoveryStretchStart ?? .distantPast,
                                  recoveryStartProgress: recoveryStartProgress)
        return Group {
            if speaking && !reduceMotion && action == nil && !walking {
                TimelineView(.animation(minimumInterval: 0.14)) { context in
                    let phase = context.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: 0.56) / 0.56
                    let lift = sin(phase * .pi * 2)
                    companion
                        .offset(y: lift < 0 ? lift * 1.4 : 0)
                        .scaleEffect(x: 1, y: 1 + abs(lift) * 0.004, anchor: .bottom)
                }
            } else {
                companion
            }
        }
    }
}
