import Flutter
import WebKit

/// Per-view page callbacks and user scripts. WKFrameInfo supplies the sender's origin.
final class WebViewPageDelegate: NSObject, WKScriptMessageHandlerWithReply {
  private weak var webView: WKWebView?
  private let content: WKUserContentController
  private let channel: FlutterMethodChannel
  var diaryPushBridge: DiaryPushBridge?
  private let bridgeName = "wwvvPageBridge"
  private let bootstrap = WKUserScript(source: """
    Object.defineProperty(window, 'wwvv', {
      value: Object.freeze({callHandler(name, ...args) {
        return window.webkit.messageHandlers.wwvvPageBridge.postMessage({name, args});
      }}), configurable: false
    });
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
  private var scripts: [(name: String, script: WKUserScript)] = []
  private var handlers: [String: Set<String>] = [:]
  private var hasNavigationPolicy = false
  private var generation = 0

  init(webView: WKWebView, channel: FlutterMethodChannel) {
    self.webView = webView
    self.content = webView.configuration.userContentController
    self.channel = channel
    super.init()
    content.addUserScript(bootstrap)
    content.addScriptMessageHandler(self, contentWorld: .page, name: bridgeName)
  }

  func invalidate() {
    diaryPushBridge = nil
    reset()
    content.removeScriptMessageHandler(forName: bridgeName, contentWorld: .page)
  }

  private func replaceScripts(_ next: [(name: String, script: WKUserScript)]) {
    // WebKit supports removing scripts only as a group. Preserve other owners' scripts.
    let owned = Set(scripts.map { ObjectIdentifier($0.script) })
    let retained = content.userScripts.filter { !owned.contains(ObjectIdentifier($0)) }
    content.removeAllUserScripts()
    retained.forEach(content.addUserScript)
    scripts = next
    next.forEach { content.addUserScript($0.script) }
  }

  private func reset() {
    generation += 1
    hasNavigationPolicy = false
    handlers.removeAll()
    if !scripts.isEmpty { replaceScripts([]) }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) -> Bool {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "page.reset":
      reset()
    case "page.policy":
      hasNavigationPolicy = call.arguments as? Bool == true
    case "page.addHandler":
      guard let name = args?["name"] as? String, !name.isEmpty,
            let origins = args?["origins"] as? [String], !origins.isEmpty else {
        result(FlutterError(code: "invalid_handler", message: "Expected a name and explicit origins.", details: nil))
        return true
      }
      handlers[name] = Set(origins)
    case "page.removeHandler":
      if let name = call.arguments as? String { handlers.removeValue(forKey: name) }
    case "page.addScript":
      guard let name = args?["name"] as? String, !name.isEmpty,
            let source = args?["source"] as? String else {
        result(FlutterError(code: "invalid_script", message: "Expected a named user script.", details: nil))
        return true
      }
      let time: WKUserScriptInjectionTime = args?["start"] as? Bool == true ? .atDocumentStart : .atDocumentEnd
      let script = WKUserScript(source: source, injectionTime: time, forMainFrameOnly: args?["mainFrameOnly"] as? Bool ?? true)
      var next = scripts
      if let index = next.firstIndex(where: { $0.name == name }) {
        next[index] = (name, script)
      } else {
        next.append((name, script))
      }
      replaceScripts(next)
    case "page.removeScript":
      if let name = call.arguments as? String { replaceScripts(scripts.filter { $0.name != name }) }
    default:
      return false
    }
    result(nil)
    return true
  }

  private func originString(_ origin: WKSecurityOrigin) -> String? {
    let scheme = origin.protocol.lowercased()
    guard ["https", "http"].contains(scheme), !origin.host.isEmpty else { return nil }
    let rawHost = origin.host.lowercased()
    let host = rawHost.contains(":") && !rawHost.hasPrefix("[") ? "[\(rawHost)]" : rawHost
    let port = origin.port
    let defaultPort = scheme == "https" ? 443 : 80
    return "\(scheme)://\(host)" + (port == 0 || port == defaultPort ? "" : ":\(port)")
  }

  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                             replyHandler: @escaping (Any?, String?) -> Void) {
    guard message.webView === webView, message.frameInfo.isMainFrame else {
      replyHandler(nil, "Handler requires the main frame of its WebView.")
      return
    }
    guard let body = message.body as? [String: Any], let name = body["name"] as? String,
          let arguments = body["args"] as? [Any], JSONSerialization.isValidJSONObject(arguments) else {
      replyHandler(nil, "Expected a handler name and JSON argument list.")
      return
    }
    if name == "getFCMToken", let bridge = diaryPushBridge {
      guard arguments.isEmpty, let token = bridge.token(for: message.frameInfo) else {
        replyHandler(nil, "Token unavailable for this request.")
        return
      }
      #if DEBUG
      print("[WebView] getFCMToken returning mobile_push_token=\(token)")
      #endif
      replyHandler(token, nil)
      return
    }
    guard let origin = originString(message.frameInfo.securityOrigin), handlers[name]?.contains(origin) == true else {
      replyHandler(nil, "Handler unavailable for this origin.")
      return
    }
    let epoch = generation
    channel.invokeMethod("page.message", arguments: ["name": name, "origin": origin, "args": arguments]) {
      [weak self] value in
      guard let self, self.generation == epoch, self.handlers[name]?.contains(origin) == true else {
        replyHandler(nil, "Handler has been removed.")
        return
      }
      if let error = value as? FlutterError {
        replyHandler(nil, error.message ?? error.code)
      } else if let value, !JSONSerialization.isValidJSONObject([value]) {
        replyHandler(nil, "Handler result must be JSON-compatible.")
      } else {
        replyHandler(value ?? NSNull(), nil)
      }
    }
  }

  func decide(_ action: WKNavigationAction, completion: @escaping (WKNavigationActionPolicy) -> Void) {
    guard hasNavigationPolicy else { completion(.allow); return }
    guard let url = action.request.url else { completion(.cancel); return }
    let epoch = generation
    // A delegate that takes no decision must not stall WebKit indefinitely.
    var pending: ((WKNavigationActionPolicy) -> Void)? = completion
    let timeout = DispatchWorkItem {
      pending?(.cancel)
      pending = nil
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: timeout)
    let request: [String: Any] = [
      "url": url.absoluteString, "method": action.request.httpMethod ?? "GET",
      "mainFrame": action.targetFrame?.isMainFrame ?? false,
      "newWindow": action.targetFrame == nil, "type": action.navigationType.rawValue,
    ]
    channel.invokeMethod("page.navigation", arguments: request) { [weak self] reply in
      timeout.cancel()
      let allowed = self?.generation == epoch && (reply as? Bool) == true
      pending?(allowed ? .allow : .cancel)
      pending = nil
    }
  }

  func observe(_ response: WKNavigationResponse) {
    guard let http = response.response as? HTTPURLResponse, http.statusCode >= 400,
          let url = http.url else { return }
    channel.invokeMethod("page.httpError", arguments: [
      "url": url.absoluteString, "status": http.statusCode, "mainFrame": response.isForMainFrame,
    ])
  }

  func lifecycle(_ kind: String, url: URL?, error: String? = nil) {
    channel.invokeMethod("page.lifecycle", arguments: [
      "kind": kind, "url": url?.absoluteString as Any? ?? NSNull(), "error": error as Any? ?? NSNull(),
    ])
  }
}
