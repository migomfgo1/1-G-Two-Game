import Flutter
import UIKit
import WebKit

final class WebViewControls {
  private var installedRules: WKContentRuleList?
  private var revision = 0

  static func configuration(_ settings: [String: Any]) -> WKWebViewConfiguration {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = settings["incognito"] as? Bool == true ? .nonPersistent() : .default()
    config.defaultWebpagePreferences.allowsContentJavaScript = settings["javaScriptEnabled"] as? Bool ?? true
    config.allowsInlineMediaPlayback = settings["allowsInlineMediaPlayback"] as? Bool ?? true
    config.mediaTypesRequiringUserActionForPlayback =
      settings["mediaPlaybackRequiresUserGesture"] as? Bool == false ? [] : .all
    return config
  }

  func handle(_ call: FlutterMethodCall, webView: WKWebView, result: @escaping FlutterResult) -> Bool {
    switch call.method {
    case "userAgent":
      webView.customUserAgent = call.arguments as? String
    case "pageZoom":
      guard let factor = call.arguments as? Double, factor.isFinite, factor > 0 else {
        result(FlutterError(code: "invalid_zoom", message: "Invalid page zoom", details: nil))
        return true
      }
      webView.pageZoom = factor
    case "scrollPosition":
      let position = webView.scrollView.contentOffset
      result([position.x, position.y])
      return true
    case "scrollTo":
      guard let args = call.arguments as? [String: Any],
            let x = args["x"] as? Double, x.isFinite, let y = args["y"] as? Double, y.isFinite else {
        result(FlutterError(code: "invalid_position", message: "Invalid scroll position", details: nil))
        return true
      }
      webView.scrollView.setContentOffset(CGPoint(x: x, y: y), animated: args["animated"] as? Bool ?? false)
    case "asyncJavaScript":
      guard let args = call.arguments as? [String: Any], let body = args["body"] as? String else {
        result(FlutterError(code: "invalid_script", message: "Expected JavaScript function body", details: nil))
        return true
      }
      webView.callAsyncJavaScript(body, arguments: args["arguments"] as? [String: Any] ?? [:],
                                  in: nil, in: .page) { outcome in
        switch outcome {
        case .success(let value):
          if JSONSerialization.isValidJSONObject([value]) { result(value) }
          else { result(FlutterError(code: "unsupported_result", message: "Expected JSON value", details: nil)) }
        case .failure(let error):
          result(FlutterError(code: "javascript_error", message: error.localizedDescription, details: nil))
        }
      }
      return true
    case "webArchive":
      webView.createWebArchiveData { outcome in
        switch outcome {
        case .success(let data): result(FlutterStandardTypedData(bytes: data))
        case .failure(let error): result(FlutterError(code: "archive_error", message: error.localizedDescription, details: nil))
        }
      }
      return true
    case "contentBlockers":
      setRules(call.arguments, webView: webView, result: result)
      return true
    default: return false
    }
    result(nil)
    return true
  }

  private func setRules(_ arguments: Any?, webView: WKWebView, result: @escaping FlutterResult) {
    guard let rules = arguments as? [[String: Any]],
          let data = try? JSONSerialization.data(withJSONObject: rules),
          let source = String(data: data, encoding: .utf8) else {
      result(FlutterError(code: "invalid_rules", message: "Invalid content rules", details: nil))
      return
    }
    revision += 1
    let current = revision
    let controller = webView.configuration.userContentController
    func install(_ list: WKContentRuleList?) {
      if let old = installedRules { controller.remove(old) }
      if let list { controller.add(list) }
      installedRules = list
    }
    if rules.isEmpty { install(nil); result(nil); return }
    // A unique compilation name prevents two live views from overwriting one
    // another. Once installed, the view retains its compiled list independently.
    let id = "wwvv-" + UUID().uuidString
    let store = WKContentRuleListStore.default()!
    store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: source) { list, error in
      if let list {
        if current == self.revision { install(list) }
        store.removeContentRuleList(forIdentifier: id) { _ in }
        result(nil)
      } else {
        result(FlutterError(code: "invalid_rules", message: error?.localizedDescription, details: nil))
      }
    }
  }
}
