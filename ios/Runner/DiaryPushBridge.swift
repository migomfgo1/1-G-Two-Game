import FirebaseCore
import Flutter
import UIKit
import UserNotifications
import WebKit

/// The final main-frame URL determines whether a document can receive push details.
enum DiaryPushRecipient: Equatable {
  case local(URL)
  case website(Website)

  enum Website: String {
    case diary = "1gtwogame.cloud"
    case redirect = "1go-app.vin"
    case destination = "1gowv11.com"

    init?(url: URL) {
      guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
            url.port == nil || url.port == 443, url.user == nil, url.password == nil
      else { return nil }
      self.init(rawValue: host)
    }
  }

  var targetOrigin: String {
    switch self {
    case .local: return "*" // WKWebView requires this for file: messages.
    case .website(let site): return "https://\(site.rawValue)"
    }
  }

  func accepts(_ url: URL) -> Bool {
    switch self {
    case .local(let file):
      return url.isFileURL && url.host == file.host && url.path == file.path
    case .website(let site):
      return Website(url: url) == site
    }
  }
}

@MainActor
final class DiaryPushBridge: NSObject {
  private weak var webView: WKWebView?
  private let recipient: DiaryPushRecipient
  private var lastMessage: [String: String]?
  private var observing = false
  private var revision = 0

  init?(webView: WKWebView, assetURL: URL?, allowExternalHttps: Bool) {
    guard let url = webView.url else { return nil }
    if url.isFileURL {
      let key = FlutterDartProject.lookupKey(forAsset: "assets/web/index.html")
      guard let assetURL, assetURL == Bundle.main.url(forResource: key, withExtension: nil) else { return nil }
      recipient = .local(assetURL)
    } else {
      guard allowExternalHttps, let site = DiaryPushRecipient.Website(url: url) else { return nil }
      recipient = .website(site)
    }
    guard recipient.accepts(url) else { return nil }
    self.webView = webView
    super.init()
  }

  func token(for frame: WKFrameInfo) -> String? {
    guard frame.isMainFrame, let url = webView?.url, recipient.accepts(url),
          let app = UIApplication.shared.delegate as? AppDelegate else { return nil }
    // The sender can belong to a previous document during navigation.
    let origin = frame.securityOrigin
    switch recipient {
    case .local:
      guard origin.protocol == "file", let file = frame.request.url, recipient.accepts(file) else { return nil }
    case .website(.diary):
      guard origin.protocol == "https", origin.port == 0 || origin.port == 443,
            origin.host.lowercased() == url.host?.lowercased() else { return nil }
    case .website:
      // Additional destinations only receive postMessage after the document loads.
      return nil
    }
    return app.fcmToken ?? ""
  }

  func onLoadStop() {
    guard !observing else { return }
    observing = true
    for event in [AppDelegate.pushInfoDidChange, UIApplication.didBecomeActiveNotification] {
      NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: event, object: nil)
    }
    refresh()
  }

  @objc private func refresh() {
    revision += 1
    let request = revision
    Task { @MainActor [weak self] in
      let settings = await UNUserNotificationCenter.current().notificationSettings()
      guard let self, self.revision == request else { return }
      self.post(settings.authorizationStatus)
    }
  }

  private func post(_ authorization: UNAuthorizationStatus) {
    guard let webView, let url = webView.url, recipient.accepts(url),
          let app = UIApplication.shared.delegate as? AppDelegate,
          let options = FirebaseApp.app()?.options, let projectID = options.projectID
    else { return }

    let allowed = [.authorized, .provisional, .ephemeral].contains(authorization)
    let message = [
      "isWebView": "ios",
      "version": "iOS_\(UIDevice.current.systemVersion)",
      "project_id": projectID,
      "Firebase_projectName": options.bundleID,
      "mobile_push_token": app.fcmToken ?? "",
      "push_receive": String(allowed),
    ]
    guard message != lastMessage else { return }
    lastMessage = message

    #if DEBUG
    if let data = try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes]) {
      let target = url.isFileURL ? "local diary" : recipient.targetOrigin
      print("[WebView] before postMessage target=\(target) payload=\(String(decoding: data, as: UTF8.self))")
    }
    #endif

    // Recheck in WebKit in case navigation raced the asynchronous settings lookup.
    let targetOrigin = recipient.targetOrigin
    webView.callAsyncJavaScript("""
      const allowed = targetOrigin === '*'
        ? location.protocol === 'file:' && location.href === expectedURL
        : location.origin === targetOrigin;
      if (allowed && window.parent === window && document.readyState === 'complete') {
        window.parent.postMessage(payload, targetOrigin);
        return true;
      }
      return false;
      """, arguments: ["payload": message, "expectedURL": url.absoluteString,
                       "targetOrigin": targetOrigin],
      in: nil, in: .page) { [weak self] result in
        let dispatched = (try? result.get() as? Bool) == true
        if !dispatched, self?.lastMessage == message { self?.lastMessage = nil }
        #if DEBUG
        let status = dispatched ? "dispatched" : "skipped"
        print("[WebView] postMessage \(status) target=\(targetOrigin)")
        #endif
      }
  }
}
