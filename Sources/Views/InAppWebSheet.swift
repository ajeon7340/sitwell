import SwiftUI
import WebKit

/// Help and legal pages stay inside Sitwell so Safari never backgrounds an active
/// AirPods posture session.
struct InAppWebDestination: Identifiable {
    let title: String
    let url: URL

    var id: String { url.absoluteString }
}

struct InAppWebSheet: View {
    let destination: InAppWebDestination
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SitwellWebView(url: destination.url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(destination.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { dismiss() }
                            .font(.body.weight(.semibold))
                    }
                }
        }
    }
}

private struct SitwellWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero)
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
