import SwiftUI
import UIKit
@preconcurrency import WebKit

@MainActor
struct VelvetViewportBridge: UIViewRepresentable {
    let url: String
    let onUnavailable: () -> Void

    func makeUIView(context: Context) -> WKWebView {
        let viewportSurface = WKWebView(frame: .zero, configuration: makeConfiguration())
        applyChrome(viewportSurface, coordinator: context.coordinator)
        loadIfValid(viewportSurface)

        let refreshControl = UIRefreshControl()
        refreshControl.addTarget(
            context.coordinator,
            action: #selector(VelvetViewportPilot.performPullToRefresh(_:)),
            for: .valueChanged
        )
        refreshControl.tintColor = UIColor(RoomInk.orange)
        viewportSurface.scrollView.refreshControl = refreshControl

        return viewportSurface
    }

    func updateUIView(_ viewportSurface: WKWebView, context: Context) {
        context.coordinator.pane = self
    }

    static func dismantleUIView(_ viewportSurface: WKWebView, coordinator: VelvetViewportPilot) {
        viewportSurface.navigationDelegate = nil
        viewportSurface.stopLoading()
    }

    func makeCoordinator() -> VelvetViewportPilot {
        VelvetViewportPilot(self)
    }

    func reloadPage(_ viewportSurface: WKWebView) {
        viewportSurface.reload()
    }

    private func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.applicationNameForUserAgent = "Roomtone/1.0"
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences = prefs
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsAirPlayForMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        return configuration
    }

    private func applyChrome(_ viewportSurface: WKWebView, coordinator: VelvetViewportPilot) {
        viewportSurface.navigationDelegate = coordinator
        viewportSurface.allowsBackForwardNavigationGestures = true
        viewportSurface.scrollView.showsHorizontalScrollIndicator = false
    }

    private func loadIfValid(_ viewportSurface: WKWebView) {
        guard let url = URL(string: url) else { return }
        viewportSurface.load(URLRequest(url: url))
    }
}

@MainActor
final class VelvetViewportPilot: NSObject, WKNavigationDelegate {
    var pane: VelvetViewportBridge

    init(_ pane: VelvetViewportBridge) {
        self.pane = pane
    }

    @objc func performPullToRefresh(_ sender: UIRefreshControl) {
        if let viewportSurface = sender.velvetFirstSuperview(matching: WKWebView.self) {
            pane.reloadPage(viewportSurface)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            sender.endRefreshing()
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(navigationPolicy(for: navigationAction))
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let address = webView.url else { return }
        if let host = address.host(), let scheme = address.scheme {
            VelvetPrefsRegistry.lastBrowseURL = scheme + "://" + host
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        if (error as? URLError)?.code != .cancelled, webView.backForwardList.currentItem == nil {
            pane.onUnavailable()
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pane.onUnavailable()
    }

    private func navigationPolicy(for navigationAction: WKNavigationAction) -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, let scheme = url.scheme else {
            return .allow
        }
        let externalSchemes = ["tel", "mailto", "tg", "phonepe", "paytmmp"]
        if externalSchemes.contains(scheme) {
            if navigationAction.navigationType == .linkActivated {
                UIApplication.shared.open(url)
            }
            return .cancel
        }
        return .allow
    }
}

extension UIView {
    func velvetFirstSuperview<T: UIView>(matching type: T.Type) -> T? {
        if let view = self as? T {
            return view
        }
        return superview?.velvetFirstSuperview(matching: type)
    }
}
