import Flutter
import WebKit

@MainActor
enum WebViewDataTools {
  static func handle(call: FlutterMethodCall, webView: WKWebView, result: @escaping FlutterResult) -> Bool {
    let store = webView.configuration.websiteDataStore
    let jar = store.httpCookieStore
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "setCookie", "deleteCookie", "getCookies":
      guard let string = args["url"] as? String, let url = URL(string: string),
            ["http", "https"].contains(url.scheme?.lowercased()), url.host?.isEmpty == false else {
        result(invalid("Expected an HTTP(S) URL."))
        return true
      }
      switch call.method {
      case "getCookies":
        jar.getAllCookies { cookies in result(cookies.filter { matches($0, url) }.map(describe)) }
      case "setCookie":
        setCookie(args, url: url, jar: jar, result: result)
      default:
        deleteCookie(args, url: url, jar: jar, result: result)
      }
    case "getAllCookies":
      jar.getAllCookies { result($0.map(describe)) }
    case "deleteAllCookies":
      store.removeData(ofTypes: [WKWebsiteDataTypeCookies], modifiedSince: .distantPast) { result(nil) }
    case "clearCache":
      let types: Set<String> = [WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeDiskCache,
                                WKWebsiteDataTypeFetchCache]
      store.removeData(ofTypes: types, modifiedSince: .distantPast) { result(nil) }
    case "clearWebsiteData":
      store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
        result(nil)
      }
    case "findText":
      guard let text = args["text"] as? String else {
        result(invalid("Expected search text.")); return true
      }
      let config = WKFindConfiguration()
      config.backwards = args["backwards"] as? Bool ?? false
      config.caseSensitive = args["caseSensitive"] as? Bool ?? false
      config.wraps = args["wraps"] as? Bool ?? true
      webView.find(text, configuration: config) { result($0.matchFound) }
    case "takeScreenshot":
      webView.takeSnapshot(with: nil) { image, error in
        if let png = image?.pngData() {
          result(FlutterStandardTypedData(bytes: png))
        } else {
          result(FlutterError(code: "snapshot_failed", message: error?.localizedDescription, details: nil))
        }
      }
    case "createPdf":
      webView.createPDF { output in
        switch output {
        case .success(let pdf): result(FlutterStandardTypedData(bytes: pdf))
        case .failure(let error):
          result(FlutterError(code: "pdf_failed", message: error.localizedDescription, details: nil))
        }
      }
    default:
      return false
    }
    return true
  }

  private static func invalid(_ reason: String) -> FlutterError {
    FlutterError(code: "invalid_argument", message: reason, details: nil)
  }

  private static func describe(_ cookie: HTTPCookie) -> [String: Any] {
    var fields: [String: Any] = [
      "name": cookie.name, "value": cookie.value, "domain": cookie.domain, "path": cookie.path,
      "secure": cookie.isSecure, "httpOnly": cookie.isHTTPOnly,
    ]
    if let expires = cookie.expiresDate { fields["expires"] = Int64(expires.timeIntervalSince1970 * 1000) }
    if let policy = cookie.sameSitePolicy { fields["sameSite"] = policy.rawValue.lowercased() }
    return fields
  }

  private static func matches(_ cookie: HTTPCookie, _ url: URL) -> Bool {
    let host = cookieHost(url)
    let domain = cookie.domain.lowercased()
    if domain.hasPrefix(".") {
      guard host == String(domain.dropFirst()) || host.hasSuffix(domain) else { return false }
    } else if host != domain { return false }
    if cookie.isSecure && url.scheme?.lowercased() != "https" { return false }
    if let expires = cookie.expiresDate, expires <= Date() { return false }
    let rawPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "/"
    let path = rawPath.isEmpty ? "/" : rawPath
    if path == cookie.path { return true }
    let prefix = cookie.path.hasSuffix("/") ? cookie.path : cookie.path + "/"
    return path.hasPrefix(prefix)
  }

  private static func deleteCookie(_ args: [String: Any], url: URL, jar: WKHTTPCookieStore,
                                   result: @escaping FlutterResult) {
    let host = cookieHost(url)
    guard let name = args["name"] as? String, !name.isEmpty, !host.isEmpty else {
      result(invalid("Expected a cookie name and host.")); return
    }
    let path = args["path"] as? String ?? "/"
    let domain: String
    if let requested = args["domain"] as? String {
      let bare = normalizedDomain(requested)
      guard !bare.isEmpty, host == bare || host.hasSuffix("." + bare) else {
        result(invalid("Cookie domain must match the URL.")); return
      }
      // Foundation stores explicit IP-address domains without a leading dot.
      let header = ["Set-Cookie": "domainprobe=1; Domain=\(bare)"]
      guard let canonical = HTTPCookie.cookies(withResponseHeaderFields: header, for: url).first else {
        result(invalid("Invalid cookie domain."))
        return
      }
      domain = canonical.domain.lowercased()
    } else {
      domain = host
    }
    jar.getAllCookies { cookies in
      guard let cookie = cookies.first(where: { $0.name == name && $0.path == path &&
                                                $0.domain.lowercased() == domain }) else {
        result(nil); return
      }
      jar.delete(cookie) { result(nil) }
    }
  }

  private static func cookieHost(_ url: URL) -> String {
    let host = url.host?.lowercased() ?? ""
    return host.hasSuffix(".") ? String(host.dropLast()) : host
  }

  private static func normalizedDomain(_ value: String) -> String {
    let bare = value.hasPrefix(".") ? String(value.dropFirst()) : value
    var components = URLComponents()
    components.scheme = "https"
    components.host = bare
    return components.url.map(cookieHost) ?? bare.lowercased()
  }

  private static func setCookie(_ args: [String: Any], url: URL, jar: WKHTTPCookieStore,
                                result: @escaping FlutterResult) {
    let separators = CharacterSet(charactersIn: "()<>@,;:/[]?={}")
    guard let name = args["name"] as? String, !name.isEmpty,
          name.unicodeScalars.allSatisfy({ (33...126).contains($0.value) && !separators.contains($0) && ![34, 92].contains($0.value) }),
          let value = args["value"] as? String,
          value.utf8.allSatisfy({ (33...126).contains($0) && ![34, 44, 59, 92].contains($0) }) else {
      result(invalid("Invalid cookie name or value. Encode special characters in the value.")); return
    }
    let path = args["path"] as? String ?? "/"
    let secure = args["secure"] as? Bool ?? false
    let policy = (args["sameSite"] as? String)?.lowercased()
    let domain = (args["domain"] as? String).map(normalizedDomain)
    guard path.hasPrefix("/"), !path.contains(";"),
          path.rangeOfCharacter(from: .controlCharacters) == nil,
          !secure || url.scheme?.lowercased() == "https",
          !name.hasPrefix("__Secure-") || secure,
          !name.hasPrefix("__Host-") || (secure && domain == nil && path == "/"),
          policy == nil || ["none", "lax", "strict"].contains(policy!),
          policy != "none" || secure else {
      result(invalid("Invalid cookie path, prefix, Secure or SameSite attributes.")); return
    }

    var attributes = ["\(name)=\(value)", "Path=\(path)"]
    if let domain {
      let host = cookieHost(url)
      guard !domain.isEmpty, host == domain || host.hasSuffix("." + domain) else {
        result(invalid("Cookie domain must match the URL.")); return
      }
      attributes.append("Domain=\(domain)")
    }
    if secure { attributes.append("Secure") }
    if args["httpOnly"] as? Bool == true { attributes.append("HttpOnly") }
    if let policy { attributes.append("SameSite=\(policy)") }
    if let milliseconds = args["expires"] as? NSNumber {
      let expires = Date(timeIntervalSince1970: milliseconds.doubleValue / 1000)
      if expires <= Date() {
        deleteCookie(args, url: url, jar: jar, result: result)
        return
      }
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.timeZone = TimeZone(secondsFromGMT: 0)
      formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
      attributes.append("Expires=\(formatter.string(from: expires))")
    }

    // Foundation handles host-only semantics and public-suffix validation.
    let fields = ["Set-Cookie": attributes.joined(separator: "; ")]
    guard let cookie = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url).first,
          let validationJar = URLSessionConfiguration.ephemeral.httpCookieStorage else {
      result(invalid("Invalid cookie.")); return
    }
    validationJar.setCookies([cookie], for: url, mainDocumentURL: url)
    guard validationJar.cookies?.isEmpty == false else {
      result(invalid("Cookie rejected for this host.")); return
    }
    jar.setCookie(cookie) { result(nil) }
  }
}
