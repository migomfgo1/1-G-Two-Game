part of 'wwvv_webview.dart';

enum WwvvSameSite { lax, strict, none }

/// A cookie returned by the website data store associated with this view.
@immutable
class WwvvCookie {
  const WwvvCookie({
    required this.name,
    required this.value,
    required this.domain,
    required this.path,
    required this.secure,
    required this.httpOnly,
    this.expires,
    this.sameSite,
  });

  final String name;
  final String value;
  final String domain;
  final String path;
  final bool secure;
  final bool httpOnly;
  final DateTime? expires;
  final WwvvSameSite? sameSite;
  bool get hostOnly => !domain.startsWith('.');

  factory WwvvCookie._fromMap(Map<Object?, Object?> data) {
    final milliseconds = data['expires'] as int?;
    return WwvvCookie(
      name: data['name'] as String,
      value: data['value'] as String,
      domain: data['domain'] as String,
      path: data['path'] as String,
      secure: data['secure'] as bool,
      httpOnly: data['httpOnly'] as bool,
      expires: milliseconds == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true),
      sameSite: WwvvSameSite.values.asNameMap()[data['sameSite']],
    );
  }
}

extension WwvvWebViewDataTools on WwvvWebViewController {
  /// With no [domain], the cookie is confined to the URL's exact host.
  Future<void> setCookie(
    Uri url, {
    required String name,
    required String value,
    String? domain,
    String path = '/',
    bool secure = false,
    bool httpOnly = false,
    DateTime? expires,
    WwvvSameSite? sameSite,
  }) => _send<void>('setCookie', {
    'url': url.toString(),
    'name': name,
    'value': value,
    'domain': domain,
    'path': path,
    'secure': secure,
    'httpOnly': httpOnly,
    'expires': expires?.millisecondsSinceEpoch,
    'sameSite': sameSite?.name,
  });

  /// Returns cookies matching this URL's host, path and scheme, including HttpOnly.
  Future<List<WwvvCookie>> getCookies(Uri url) =>
      _readCookies('getCookies', {'url': url.toString()});

  Future<List<WwvvCookie>> getAllCookies() => _readCookies('getAllCookies');

  Future<List<WwvvCookie>> _readCookies(
    String command, [
    Object? arguments,
  ]) async {
    final entries = await _send<List<Object?>>(command, arguments);
    return [
      for (final entry in entries!)
        WwvvCookie._fromMap(entry as Map<Object?, Object?>),
    ];
  }

  /// Matches the exact name, path and domain used to set the cookie.
  Future<void> deleteCookie(
    Uri url, {
    required String name,
    String path = '/',
    String? domain,
  }) => _send<void>('deleteCookie', {
    'url': url.toString(),
    'name': name,
    'path': path,
    'domain': domain,
  });

  /// Affects every view sharing this website data store.
  Future<void> deleteAllCookies() => _send<void>('deleteAllCookies');

  /// Clears memory, disk and fetch caches in the view's store.
  Future<void> clearCache() => _send<void>('clearCache');

  /// Removes all website data, including cookies, for this view's entire store.
  Future<void> clearWebsiteData() => _send<void>('clearWebsiteData');

  /// Captures the web view's visible viewport as PNG bytes.
  Future<Uint8List> takeScreenshot() async =>
      (await _send<Uint8List>('takeScreenshot'))!;

  /// Exports the current web document as PDF bytes.
  Future<Uint8List> createPdf() async => (await _send<Uint8List>('createPdf'))!;

  /// Finds the next matching text in the page, starting at its current selection.
  Future<bool> findText(
    String text, {
    bool backwards = false,
    bool caseSensitive = false,
    bool wraps = true,
  }) async => (await _send<bool>('findText', {
    'text': text,
    'backwards': backwards,
    'caseSensitive': caseSensitive,
    'wraps': wraps,
  }))!;
}
