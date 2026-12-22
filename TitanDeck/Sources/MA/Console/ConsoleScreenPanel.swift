import SwiftUI
import WebKit

/// The console's own screen, through its web remote: everything on screen 1,
/// live, and touched as if it were the console's.
struct ConsoleScreenPanel: View {
    @ObservedObject var store: ConsoleStore
    @State private var failure: String?
    @State private var loading = false
    /// Changed to load the page afresh.
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if let url = store.screenURL {
                ConsoleWebView(url: url, attempt: attempt, failure: $failure, loading: $loading)
                    .opacity(failure == nil ? 1 : 0)
            }
            if let failure {
                VStack(spacing: 14) {
                    Image(systemName: "display.trianglebadge.exclamationmark")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("The console's screen isn't showing")
                        .font(.headline)
                    Text(failure)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Try again", systemImage: "arrow.clockwise") { attempt += 1 }
                        .buttonStyle(.glassProminent)
                }
                .padding(24)
                .frame(maxWidth: 420)
            } else if loading {
                ProgressView().controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.07))
        .clipShape(.rect(cornerRadius: 14))
        .overlay(alignment: .topTrailing) {
            if failure == nil {
                Button("Reload the screen", systemImage: "arrow.clockwise") { attempt += 1 }
                    .labelStyle(.iconOnly)
                    .font(.caption.weight(.semibold))
                    .padding(8)
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .padding(8)
                    .opacity(0.7)
            }
        }
        .onChange(of: store.state) { _, state in
            // The console's back: so is its screen, probably.
            if state == .connected, failure != nil { attempt += 1 }
        }
    }
}

private struct ConsoleWebView: UIViewRepresentable {
    let url: URL
    let attempt: Int
    @Binding var failure: String?
    @Binding var loading: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.allowsInlineMediaPlayback = true
        settings.mediaTypesRequiringUserActionForPlayback = []
        // The page is the console's screen, not a site: nothing kept.
        settings.websiteDataStore = .nonPersistent()
        settings.defaultWebpagePreferences.preferredContentMode = .desktop
        let view = WKWebView(frame: .zero, configuration: settings)
        view.navigationDelegate = context.coordinator
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.scrollView.minimumZoomScale = 1
        view.scrollView.maximumZoomScale = 1
        view.isOpaque = false
        view.backgroundColor = .clear
        context.coordinator.load(url, attempt: attempt, in: view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.load(url, attempt: attempt, in: view)
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        // Frees one of the console's few web remote places straight away.
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: ConsoleWebView
        private var loaded: (URL, Int)?

        init(_ parent: ConsoleWebView) { self.parent = parent }

        func load(_ url: URL, attempt: Int, in view: WKWebView) {
            if let loaded, loaded == (url, attempt) { return }
            loaded = (url, attempt)
            view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8))
        }

        private func tell(_ failure: String?, loading: Bool) {
            // Not during a SwiftUI update.
            DispatchQueue.main.async { [parent] in
                parent.failure = failure
                parent.loading = loading
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            tell(nil, loading: true)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            tell(nil, loading: false)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            failed(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            failed(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            tell("iPadOS closed the page to save memory.", loading: false)
        }

        private func failed(_ error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            tell("Check the web remote is on: Menu > Network > Web Remote on a grandMA3, Setup > Console > Global Settings > Remotes on a grandMA2. The keys, encoders and playbacks here don't need it.", loading: false)
        }
    }
}
