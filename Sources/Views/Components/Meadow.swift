import SwiftUI

/// Hills follow the card bounds. The sun, leaves and flowers use a single scale
/// so they keep their shape on short cards and in the companion picker.
struct Meadow: View {
    var body: some View {
        Canvas(opaque: true) { context, size in
            let w = size.width, h = size.height
            let unit = min(w / 360, h / 270)
            guard unit > 0 else { return }

            func paint(_ path: Path, _ top: String, _ bottom: String, edge: String? = nil) {
                let bounds = path.boundingRect
                context.fill(path, with: .linearGradient(
                    Gradient(colors: [Color(hex: top), Color(hex: bottom)]),
                    startPoint: CGPoint(x: 0, y: bounds.minY),
                    endPoint: CGPoint(x: 0, y: bounds.maxY)))
                if let edge {
                    context.stroke(path, with: .color(Color(hex: edge)), lineWidth: 1.65 * unit)
                }
            }
            func oval(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat,
                      _ color: String, angle: CGFloat = 0) {
                let path = Path(ellipseIn: CGRect(x: -a, y: -b, width: 2*a, height: 2*b))
                let transform = CGAffineTransform(translationX: x, y: y)
                    .rotated(by: angle).scaledBy(x: unit, y: unit)
                context.fill(path.applying(transform), with: .color(Color(hex: color)))
            }

            paint(Path(CGRect(origin: .zero, size: size)), "DCEBD7", "FFF1CF")
            oval(w * 0.806, h * 0.223, 25, 25, "FFF0BC")
            oval(w * 0.806, h * 0.223, 21, 21, "FFDC89")
            func cloud(_ x: CGFloat, _ y: CGFloat, _ scale: CGFloat) {
                let s = unit * scale
                oval(x, y, 33*scale, 7*scale, "FFF9E7")
                oval(x-11*s, y-5*s, 12*scale, 10*scale, "FFF9E7")
                oval(x+5*s, y-7*s, 14*scale, 14*scale, "FFF9E7")
            }
            cloud(w * 0.16, h * 0.31, 0.94)
            cloud(w * 0.89, h * 0.29, 0.76)

            func hill(_ left: CGFloat, _ a: CGFloat, _ b: CGFloat, _ right: CGFloat,
                      _ top: String, _ bottom: String, _ edge: String) {
                var p = Path()
                p.move(to: CGPoint(x: -4, y: h*left))
                p.addCurve(to: CGPoint(x: w+4, y: h*right),
                           control1: CGPoint(x: w*0.32, y: h*a),
                           control2: CGPoint(x: w*0.64, y: h*b))
                p.addLine(to: CGPoint(x: w+4, y: h+4))
                p.addLine(to: CGPoint(x: -4, y: h+4))
                p.closeSubpath()
                paint(p, top, bottom, edge: edge)
            }
            hill(0.54, 0.59, 0.30, 0.46, "D8DDA9", "C1CE94", "C6CC99")
            hill(0.44, 0.40, 0.64, 0.59, "C4D496", "A3BE7D", "AEBD83")

            func tree(_ x: CGFloat, _ y: CGFloat, _ scale: CGFloat, pale: Bool) {
                let s = unit * scale
                let canopy = Path(ellipseIn: CGRect(x: x-18*s, y: y-62*s, width: 36*s, height: 49*s))
                paint(canopy, pale ? "BCCB83" : "A5BB74", pale ? "A1B774" : "8EA565",
                      edge: pale ? "98A96D" : "81945C")
                oval(x-8*s, y-47*s, 3*scale, 6*scale, pale ? "D9E197" : "C6D284", angle: 0.46)
                var trunk = Path()
                trunk.move(to: CGPoint(x: x, y: y))
                trunk.addLine(to: CGPoint(x: x, y: y-29*s))
                trunk.move(to: CGPoint(x: x, y: y-17*s))
                trunk.addLine(to: CGPoint(x: x-7*s, y: y-24*s))
                context.stroke(trunk, with: .color(Color(hex: "80724D")),
                               style: StrokeStyle(lineWidth: 3*s, lineCap: .round))
            }
            tree(w*0.17, h*0.61, 0.73, pale: true)
            tree(w*0.073, h*0.63, 1.1, pale: false)
            tree(w*0.91, h*0.57, 0.85, pale: true)
            tree(w*0.99, h*0.58, 1.22, pale: false)
            hill(0.59, 0.66, 0.54, 0.54, "AEC47D", "8FA962", "96AC69")
            hill(0.72, 0.61, 0.65, 0.74, "E1E4A3", "C0D080", "B8C67B")
            hill(0.87, 0.99, 1.02, 0.84, "A6BD71", "9CB368", "9DB36A")

            func sprig(_ x: CGFloat, _ y: CGFloat, _ scale: CGFloat, flower: Bool) {
                let s = unit * scale
                oval(x-3*s, y-4*s, 2*scale, 6*scale, "809C58", angle: -0.65)
                oval(x+3*s, y-3*s, 2*scale, 5*scale, "90AA59", angle: 0.79)
                if flower {
                    oval(x, y-7*s, 1*scale, 7*scale, "809C58")
                    for petal in 0..<5 {
                        let a = CGFloat(petal) * .pi * 0.4
                        oval(x + sin(a)*4*s, y - (13+cos(a)*4)*s, 2.8*scale, 3.2*scale, "FFF9DF", angle: a)
                    }
                    oval(x, y-13*s, 2.8*scale, 2.8*scale, "EEAF4F")
                }
            }
            for side in [false, true] {
                let offset = side ? h * 0.025 : 0
                sprig(w*(side ? 0.92 : 0.08), h*0.81-offset, 1.06, flower: true)
                sprig(w*(side ? 0.87 : 0.13), h*0.83-offset, 0.72, flower: true)
                sprig(w*(side ? 0.81 : 0.19), h*0.75-offset, 0.7, flower: false)
                sprig(w*(side ? 0.74 : 0.26), h*0.89-offset, 0.61, flower: false)
            }
        }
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
