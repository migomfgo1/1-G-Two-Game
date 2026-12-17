import Flutter
import WebKit

/// One registry per Flutter engine. WebKit creates the popup synchronously;
/// Flutter adopts that exact view when it builds the corresponding tab.
@MainActor
final class WebViewWindows {
  final class Pending: NSObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    fileprivate weak var opener: WKWebView?
    private var decisions: [(WKNavigationAction, (WKNavigationActionPolicy) -> Void)] = []
    private var wasClosed = false

    fileprivate init(configuration: WKWebViewConfiguration, opener: WKWebView) {
      // The WebKit-provided configuration retains the opener relationship and
      // website data store. Script handlers are private to each Flutter view.
      configuration.userContentController = WKUserContentController()
      self.webView = WKWebView(frame: .zero, configuration: configuration)
      self.opener = opener
      super.init()
      webView.navigationDelegate = self
      webView.uiDelegate = self
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
      decisions.append((navigationAction, decisionHandler))
    }

    func webViewDidClose(_ webView: WKWebView) {
      wasClosed = true
    }

    func resume(using delegate: WKNavigationDelegate & WKUIDelegate) {
      webView.navigationDelegate = delegate
      webView.uiDelegate = delegate
      let waiting = decisions
      decisions.removeAll()
      if wasClosed {
        for (_, respond) in waiting { respond(.cancel) }
        delegate.webViewDidClose?(webView)
        return
      }
      for (action, respond) in waiting {
        if delegate.webView?(webView, decidePolicyFor: action, decisionHandler: { respond($0) }) == nil {
          respond(.allow)
        }
      }
    }

    func cancel() {
      let waiting = decisions
      decisions.removeAll()
      for (_, respond) in waiting { respond(.cancel) }
      webView.stopLoading()
    }
  }

  private var pending: [Int: Pending] = [:]
  private var nextId = 0

  func open(configuration: WKWebViewConfiguration, opener: WKWebView,
            channel: FlutterMethodChannel) -> WKWebView {
    nextId += 1
    let id = nextId
    let entry = Pending(configuration: configuration, opener: opener)
    pending[id] = entry
    channel.invokeMethod("createWindow", arguments: id) { [weak self] response in
      if (response as? Bool) != true { self?.discard(id) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
      self?.discard(id)
    }
    return entry.webView
  }

  func take(_ id: Int) -> Pending? { pending.removeValue(forKey: id) }

  func discardChildren(of opener: WKWebView) {
    for id in pending.compactMap({ $0.value.opener === opener ? $0.key : nil }) {
      discard(id)
    }
  }

  private func discard(_ id: Int) {
    pending.removeValue(forKey: id)?.cancel()
  }
}
