import SwiftData
import SwiftUI
import WebKit

private struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// Amazon's own pages inside the app: for signing in, and for the things only
/// the website can do yet.
struct AmazonWebSheet: View {
    enum Purpose { case signIn, browse }

    let purpose: Purpose
    @Environment(AmazonAccount.self) private var account
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            WebViewHost(webView: account.webView)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(purpose == .signIn ? "Sign in to Amazon" : "Amazon")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(purpose == .signIn ? "Cancel" : "Done") { dismiss() }
                    }
                    if purpose == .browse {
                        ToolbarItem(placement: .primaryAction) {
                            Button("Reload", systemImage: "arrow.clockwise") { account.webView.reload() }
                        }
                    }
                }
        }
        .task {
            account.loadContentPage()
            guard purpose == .signIn else { return }
            // Amazon forwards to the content page once sign-in succeeds.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(700))
                if await account.checkSignedIn() {
                    dismiss()
                    Task { await account.sync(into: context) }
                    return
                }
            }
        }
        .interactiveDismissDisabled(purpose == .signIn)
    }
}
