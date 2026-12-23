import SwiftUI

/// A static landscape keeps time-based sprite updates independent of the scenery.
struct Meadow: View {
    var body: some View {
        Image("SitwellMeadow")
            .resizable()
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

struct SitwellPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .animation(reduced ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}
