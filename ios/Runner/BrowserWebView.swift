import Flutter
import UIKit
import WebKit

final class BrowserWebViewFactory: NSObject, FlutterPlatformViewFactory {
  private let windows: WebViewWindows
  private let messenger: FlutterBinaryMessenger

  @MainActor init(messenger: FlutterBinaryMessenger) {
    windows = WebViewWindows()
    self.messenger = messenger
    super.init()
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    BrowserWebView(frame: frame, viewId: viewId, messenger: messenger, windows: windows,
                   arguments: args as? [String: Any] ?? [:])
  }
}

final class BrowserWebView: NSObject, FlutterPlatformView, WKNavigationDelegate, WKUIDelegate {
  private final class HTMLDocument: NSObject {
    let html: String
    let baseURL: URL?
    var displayURL: URL { baseURL ?? URL(string: "about:blank")! }

    init(html: String, baseURL: URL?) {
      self.html = html
      self.baseURL = baseURL
    }
  }

  private let webView: WKWebView
  private let channel: FlutterMethodChannel
  private let windows: WebViewWindows
  private var pendingWindow: WebViewWindows.Pending?
  private let supportsWindows: Bool
  private let bundledApp: Bool
  private let allowExternalHttps: Bool
  private var assetURL: URL?
  private let pageDelegate: WebViewPageDelegate
  private let controls = WebViewControls()
  private var observations: [NSKeyValueObservation] = []
  private var currentNavigation: WKNavigation?
  private var mainFrameHTTPError = false
  private var pendingURL: URL?
  private var loadingDocument: HTMLDocument?
  private var visibleDocument: HTMLDocument?
  private let historyDocuments = NSMapTable<WKBackForwardListItem, HTMLDocument>.weakToStrongObjects()
  private var failedDocument: HTMLDocument?
  private var failedURL: URL?
  private var errorMessage: String?
  private var canDismissFailedNavigation = false

  init(frame: CGRect, viewId: Int64, messenger: FlutterBinaryMessenger, windows: WebViewWindows,
       arguments: [String: Any]) {
    self.windows = windows
    supportsWindows = arguments["supportsWindows"] as? Bool ?? false
    let settings = arguments["settings"] as? [String: Any] ?? [:]
    bundledApp = settings["bundledApp"] as? Bool == true
    allowExternalHttps = settings["allowExternalHttps"] as? Bool == true
    let windowId = arguments["windowId"] as? Int
    let pending = windowId.flatMap(windows.take)
    pendingWindow = pending
    webView = pending?.webView ?? WKWebView(frame: frame, configuration: WebViewControls.configuration(settings))
    if windowId != nil && pending == nil { errorMessage = "The request to open a new window expired." }
    channel = FlutterMethodChannel(name: "wwvv/webview/\(viewId)", binaryMessenger: messenger)
    pageDelegate = WebViewPageDelegate(webView: webView, channel: channel)
    super.init()

    if pending == nil {
      webView.navigationDelegate = self
      webView.uiDelegate = self
    }
    if let agent = settings["userAgent"] as? String { webView.customUserAgent = agent }
    webView.allowsLinkPreview = settings["linkPreview"] as? Bool ?? true
    webView.allowsBackForwardNavigationGestures = settings["backForwardGestures"] as? Bool ?? true
    if settings["pullToRefresh"] as? Bool == true {
      let refresh = UIRefreshControl()
      refresh.addTarget(self, action: #selector(refreshPage), for: .valueChanged)
      webView.scrollView.refreshControl = refresh
    }
    webView.scrollView.contentInsetAdjustmentBehavior = .never
    if bundledApp {
      webView.isOpaque = false
      webView.backgroundColor = .clear
      webView.scrollView.backgroundColor = .clear
      webView.scrollView.bounces = false
      webView.overrideUserInterfaceStyle = .dark
    }

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "disposed", message: "The WebView was closed.", details: nil))
        return
      }
      self.handle(call, result: result)
    }
    observe(\.url)
    observe(\.title)
    observe(\.isLoading)
    observe(\.estimatedProgress)
    observe(\.canGoBack)
    observe(\.canGoForward)
  }

  @objc private func refreshPage() {
    if let visibleDocument { load(visibleDocument) } else { currentNavigation = webView.reload() }
    if !webView.isLoading { webView.scrollView.refreshControl?.endRefreshing() }
  }

  deinit {
    pageDelegate.invalidate()
    DispatchQueue.main.async { [windows, webView, pendingWindow] in
      windows.discardChildren(of: webView)
      pendingWindow?.cancel()
    }
    channel.setMethodCallHandler(nil)
    observations.forEach { $0.invalidate() }
  }

  func view() -> UIView { webView }

  private func observe<Value>(_ key: KeyPath<WKWebView, Value>) {
    observations.append(webView.observe(key, options: [.new]) { [weak self] _, _ in
      self?.sendState()
    })
  }

  private var state: [String: Any] {
    [
      "url": (failedURL ?? pendingURL ?? webView.url ?? visibleDocument?.displayURL)?.absoluteString ?? "",
      "title": errorMessage == nil ? (webView.title ?? "") : "",
      "canGoBack": canDismissFailedNavigation || webView.canGoBack,
      "canGoForward": webView.canGoForward,
      "isLoading": webView.isLoading,
      "progress": webView.estimatedProgress,
      "error": errorMessage as Any? ?? NSNull(),
    ]
  }

  private func sendState() {
    if !webView.isLoading { webView.scrollView.refreshControl?.endRefreshing() }
    channel.invokeMethod("state", arguments: state)
  }

  private func clearFailure() {
    failedURL = nil
    failedDocument = nil
    errorMessage = nil
    canDismissFailedNavigation = false
  }

  private func load(_ request: URLRequest) {
    clearFailure()
    pendingURL = request.url
    loadingDocument = nil
    currentNavigation = webView.load(request)
    sendState()
  }

  private func load(_ document: HTMLDocument) {
    clearFailure()
    pendingURL = document.displayURL
    loadingDocument = document
    currentNavigation = webView.loadHTMLString(document.html, baseURL: document.baseURL)
    sendState()
  }

  private func loadAsset(_ argument: Any?, result: FlutterResult) {
    guard let asset = argument as? String,
          asset.range(of: #"\Aassets/web/[A-Za-z0-9_-][A-Za-z0-9_.-]*\.html\z"#,
                      options: .regularExpression) != nil else {
      result(FlutterError(code: "invalid_asset", message: "Expected an HTML file in assets/web/.", details: nil))
      return
    }
    let key = FlutterDartProject.lookupKey(forAsset: asset)
    guard let file = Bundle.main.url(forResource: key, withExtension: nil),
          let metadata = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
          metadata.isRegularFile == true, metadata.isSymbolicLink != true else {
      result(FlutterError(code: "missing_asset", message: "The app file could not be found.", details: asset))
      return
    }
    openAsset(file, result: result)
  }

  private func openAsset(_ file: URL, result: FlutterResult) {
    clearFailure()
    assetURL = file
    pendingURL = file
    loadingDocument = nil
    currentNavigation = webView.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
    if currentNavigation == nil {
      pendingURL = nil
      result(FlutterError(code: "asset_load_failed", message: "Could not open the HTML file.", details: file.lastPathComponent))
      return
    }
    sendState()
    result(nil)
  }

  private func httpURL(_ address: Any?) -> URL? {
    guard let address = address as? String, let url = URL(string: address),
          let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
          let host = url.host, !host.isEmpty else { return nil }
    return url
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getState":
      result(state)
      let pending = pendingWindow
      pendingWindow = nil
      pending?.resume(using: self)
      return
    case "load":
      guard let url = httpURL(call.arguments) else {
        result(FlutterError(code: "invalid_url", message: "Enter an HTTP or HTTPS address.", details: nil))
        return
      }
      var request = URLRequest(url: url)
      // WebKit supplies User-Agent. Identify the app only on explicit diary site loads.
      if bundledApp, allowExternalHttps, DiaryPushRecipient.Website(url: url) == .diary {
        request.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-App-Bundle-ID")
      }
      load(request)
    case "loadAsset":
      loadAsset(call.arguments, result: result)
      return
    case "loadRequest":
      guard let args = call.arguments as? [String: Any], let url = httpURL(args["url"]),
            let method = args["method"] as? String else {
        result(FlutterError(code: "invalid_request", message: "Invalid HTTP request", details: nil))
        return
      }
      var request = URLRequest(url: url)
      request.httpMethod = method
      request.allHTTPHeaderFields = args["headers"] as? [String: String]
      request.httpBody = (args["body"] as? FlutterStandardTypedData)?.data
      load(request)
    case "history":
      let list = webView.backForwardList
      let items = (list.backList + [list.currentItem].compactMap { $0 } + list.forwardList)
      let current = list.backList.count
      result(items.enumerated().map { index, item -> [String: Any] in
        ["offset": index - current, "title": item.title ?? "", "url": item.url.absoluteString]
      })
      return
    case "historyOffset":
      guard let offset = call.arguments as? Int, let item = webView.backForwardList.item(at: offset) else {
        result(false); return
      }
      if offset != 0 { navigate(to: item) }
      result(true)
      return
    case "loadHtml":
      guard let args = call.arguments as? [String: Any], let html = args["html"] as? String else {
        result(FlutterError(code: "invalid_html", message: "Expected an HTML string.", details: nil))
        return
      }
      let baseURL = httpURL(args["baseUrl"])
      if let base = args["baseUrl"], !(base is NSNull), baseURL == nil {
        result(FlutterError(code: "invalid_url", message: "The base URL must use HTTP or HTTPS.", details: nil))
        return
      }
      load(HTMLDocument(html: html, baseURL: baseURL))
    case "evaluateJavaScript":
      guard let script = call.arguments as? String else {
        result(FlutterError(code: "invalid_script", message: "Expected a JavaScript string.", details: nil))
        return
      }
      webView.evaluateJavaScript(script) { value, error in
        if let error {
          result(FlutterError(code: "javascript_error", message: error.localizedDescription, details: nil))
        } else if let value, !JSONSerialization.isValidJSONObject([value]) {
          result(FlutterError(code: "unsupported_result", message: "The result cannot be converted to JSON.", details: nil))
        } else {
          result(value)
        }
      }
      return
    case "back":
      if canDismissFailedNavigation {
        clearFailure()
        sendState()
      } else if let item = webView.backForwardList.backItem {
        navigate(to: item)
      }
    case "forward":
      if let item = webView.backForwardList.forwardItem { navigate(to: item) }
    case "reload":
      if let failedDocument {
        load(failedDocument)
      } else if let assetURL, let failedURL, failedURL.isFileURL, failedURL.path == assetURL.path {
        openAsset(assetURL, result: result)
        return
      } else if let failedURL {
        load(URLRequest(url: failedURL))
      } else if let visibleDocument {
        load(visibleDocument)
      } else {
        currentNavigation = webView.reload()
      }
    case "stop":
      webView.stopLoading()
    default:
      if pageDelegate.handle(call, result: result) ||
          WebViewDataTools.handle(call: call, webView: webView, result: result) ||
          controls.handle(call, webView: webView, result: result) { return }
      result(FlutterMethodNotImplemented)
      return
    }
    result(nil)
  }

  private func navigate(to item: WKBackForwardListItem) {
    clearFailure()
    pendingURL = item.url
    loadingDocument = historyDocuments.object(forKey: item)
    currentNavigation = webView.go(to: item)
    sendState()
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    pageDelegate.diaryPushBridge = nil
    mainFrameHTTPError = false
    if navigation !== currentNavigation {
      pendingURL = nil
      loadingDocument = nil
    }
    currentNavigation = navigation
    pageDelegate.lifecycle("start", url: pendingURL ?? webView.url)
    clearFailure()
    sendState()
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    guard navigation === currentNavigation else { return }
    let item = webView.backForwardList.currentItem
    visibleDocument = loadingDocument ?? item.flatMap { historyDocuments.object(forKey: $0) }
    if let document = visibleDocument, let item { historyDocuments.setObject(document, forKey: item) }
    // Let page scripts request the token before all subresources finish loading.
    if bundledApp, visibleDocument == nil, !mainFrameHTTPError {
      pageDelegate.diaryPushBridge = DiaryPushBridge(webView: webView, assetURL: assetURL,
                                                    allowExternalHttps: allowExternalHttps)
    }
    pendingURL = nil
    sendState()
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard navigation === currentNavigation else { return }
    pendingURL = nil
    loadingDocument = nil
    // One stop event per finished main document, including the final redirect destination.
    pageDelegate.lifecycle("stop", url: webView.url ?? visibleDocument?.displayURL)
    pageDelegate.diaryPushBridge?.onLoadStop()
    sendState()
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
               withError error: Error) {
    recordFailure(navigation, error: error as NSError, provisional: true)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    recordFailure(navigation, error: error as NSError, provisional: false)
  }

  private func recordFailure(_ navigation: WKNavigation?, error: NSError, provisional: Bool) {
    guard navigation === currentNavigation else { return }
    pageDelegate.diaryPushBridge = nil
    if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled {
      pendingURL = nil
      loadingDocument = nil
      sendState()
      return
    }
    failedDocument = loadingDocument ?? (provisional ? nil : visibleDocument)
    failedURL = failedDocument?.displayURL ?? (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
      ?? pendingURL ?? webView.url
    pendingURL = nil
    loadingDocument = nil
    canDismissFailedNavigation = provisional && webView.backForwardList.currentItem != nil
      && webView.backForwardList.currentItem?.url == webView.url
    pageDelegate.lifecycle("error", url: failedURL, error: error.localizedDescription)
    errorMessage = error.localizedDescription
    sendState()
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    pageDelegate.diaryPushBridge = nil
    failedDocument = loadingDocument ?? visibleDocument
    failedURL = pendingURL ?? webView.url ?? failedDocument?.displayURL
    pendingURL = nil
    loadingDocument = nil
    canDismissFailedNavigation = false
    errorMessage = "The web page stopped responding. Reload the page to try again."
    pageDelegate.lifecycle("error", url: failedURL, error: errorMessage)
    sendState()
  }

  private func allowsBundledNavigation(_ action: WKNavigationAction) -> Bool {
    guard let url = action.request.url else { return false }
    if url.isFileURL {
      return action.targetFrame?.isMainFrame == true && url.host == assetURL?.host
        && url.path == assetURL?.path
    }
    guard allowExternalHttps, url.scheme?.lowercased() == "https",
          let host = url.host, !host.isEmpty else { return false }
    // New-window links from the main frame open in the current view.
    return action.targetFrame != nil || action.sourceFrame.isMainFrame
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    if bundledApp && !allowsBundledNavigation(action) {
      decisionHandler(.cancel)
      return
    }
    pageDelegate.decide(action) { [weak self] policy in
      if policy == .cancel, action.targetFrame?.isMainFrame == true, let self,
         self.pendingURL == action.request.url {
        self.pendingURL = nil
        self.loadingDocument = nil
        self.sendState()
      }
      decisionHandler(policy)
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
               decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    if response.isForMainFrame, let http = response.response as? HTTPURLResponse {
      mainFrameHTTPError = http.statusCode >= 400
    }
    pageDelegate.observe(response)
    decisionHandler(.allow)
  }

  func webViewDidClose(_ webView: WKWebView) {
    channel.invokeMethod("closeWindow", arguments: nil)
  }

  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
               for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if bundledApp {
      if navigationAction.targetFrame == nil && allowsBundledNavigation(navigationAction) {
        load(navigationAction.request)
      }
      return nil
    }
    if supportsWindows && navigationAction.targetFrame == nil {
      return windows.open(configuration: configuration, opener: webView, channel: channel)
    }
    if navigationAction.targetFrame == nil,
       let scheme = navigationAction.request.url?.scheme?.lowercased(),
       ["https", "http"].contains(scheme) {
      load(navigationAction.request)
    }
    return nil
  }

  private func present(_ dialog: UIAlertController) -> Bool {
    guard let presenter = webView.window?.rootViewController,
          presenter.presentedViewController == nil,
          !presenter.isBeingDismissed else { return false }
    presenter.present(dialog, animated: true)
    return true
  }

  private func dialog(message: String, frame: WKFrameInfo) -> UIAlertController {
    let origin = frame.securityOrigin.host
    return UIAlertController(title: origin.isEmpty ? "Web page" : origin,
                             message: message, preferredStyle: .alert)
  }

  func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
               initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
    let alert = dialog(message: message, frame: frame)
    alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
    if !present(alert) { completionHandler() }
  }

  func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
               initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
    let alert = dialog(message: message, frame: frame)
    alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
    alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
    if !present(alert) { completionHandler(false) }
  }

  func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
               defaultText: String?, initiatedByFrame frame: WKFrameInfo,
               completionHandler: @escaping (String?) -> Void) {
    let alert = dialog(message: prompt, frame: frame)
    alert.addTextField { field in field.text = defaultText }
    alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
    alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in
      completionHandler(alert?.textFields?.first?.text)
    })
    if !present(alert) { completionHandler(nil) }
  }
}
