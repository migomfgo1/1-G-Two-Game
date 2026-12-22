part of 'wwvv_webview.dart';

/// Creation settings. A popup inherits the WebKit configuration of its opener.
@immutable
class WwvvWebViewSettings {
  const WwvvWebViewSettings({
    this.bundledApp = false,
    this.allowExternalHttps = false,
    this.incognito = false,
    this.javaScriptEnabled = true,
    this.userAgent,
    this.allowsInlineMediaPlayback = true,
    this.mediaPlaybackRequiresUserGesture = true,
    this.backForwardGestures = true,
    this.linkPreview = true,
    this.pullToRefresh = false,
  });

  /// Confines file navigation to the HTML file selected by [WwvvWebViewController.loadAsset].
  final bool bundledApp;

  /// Allows a bundled app to follow HTTPS links in the same view.
  final bool allowExternalHttps;
  final bool incognito;
  final bool javaScriptEnabled;
  final String? userAgent;
  final bool allowsInlineMediaPlayback;
  final bool mediaPlaybackRequiresUserGesture;
  final bool backForwardGestures;
  final bool linkPreview;
  final bool pullToRefresh;

  Map<String, Object?> _toMap() => {
    'bundledApp': bundledApp,
    'allowExternalHttps': allowExternalHttps,
    'incognito': incognito,
    'javaScriptEnabled': javaScriptEnabled,
    'userAgent': userAgent,
    'allowsInlineMediaPlayback': allowsInlineMediaPlayback,
    'mediaPlaybackRequiresUserGesture': mediaPlaybackRequiresUserGesture,
    'backForwardGestures': backForwardGestures,
    'linkPreview': linkPreview,
    'pullToRefresh': pullToRefresh,
  };
}

@immutable
class WwvvHistoryItem {
  const WwvvHistoryItem(this.offset, this.url, this.title);

  /// Zero is the current item; negative offsets are in the back list.
  final int offset;
  final Uri url;
  final String title;
}

extension WwvvNavigationControls on WwvvWebViewController {
  /// Sends a top-level request. Header and body values are never sent to Dart
  /// by the navigation callback unless explicitly exposed there.
  Future<void> loadRequest(
    Uri url, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Uint8List? body,
  }) async {
    if (!WwvvWebViewController._isWebAddress(url)) {
      throw ArgumentError.value(url, 'url');
    }
    if (!RegExp(r'^[A-Za-z]+$').hasMatch(method) ||
        headers.entries.any(
          (e) =>
              e.key.isEmpty ||
              e.key.contains(RegExp(r'[\r\n:]')) ||
              e.value.contains(RegExp(r'[\r\n]')),
        )) {
      throw ArgumentError('Invalid HTTP method or header.');
    }
    await _send<void>('loadRequest', {
      'url': url.toString(),
      'method': method.toUpperCase(),
      'headers': headers,
      'body': body,
    });
  }

  /// Awaits a JavaScript function body, including a returned Promise. Argument
  /// values are passed as data by WebKit (no string interpolation).
  Future<Object?> callAsyncJavaScript(
    String functionBody, {
    Map<String, Object?> arguments = const {},
  }) => _send<Object>('asyncJavaScript', {
    'body': functionBody,
    'arguments': arguments,
  });

  Future<List<WwvvHistoryItem>> getHistory() async {
    final items = await _send<List<Object?>>('history') ?? [];
    return items
        .cast<Map>()
        .map(
          (item) => WwvvHistoryItem(
            item['offset'] as int,
            Uri.parse(item['url'] as String),
            item['title'] as String,
          ),
        )
        .toList(growable: false);
  }

  Future<bool> goToHistoryOffset(int offset) async =>
      await _send<bool>('historyOffset', offset) ?? false;

  Future<void> setUserAgent(String? value) => _send<void>('userAgent', value);
  Future<void> setPageZoom(double factor) {
    if (!factor.isFinite || factor <= 0) {
      throw ArgumentError.value(factor, 'factor');
    }
    return _send<void>('pageZoom', factor);
  }

  Future<Offset> getScrollPosition() async {
    final pos = (await _send<List<Object?>>('scrollPosition'))!;
    return Offset((pos[0] as num).toDouble(), (pos[1] as num).toDouble());
  }

  Future<void> scrollTo(Offset position, {bool animated = false}) {
    if (!position.dx.isFinite || !position.dy.isFinite) {
      throw ArgumentError.value(position);
    }
    return _send<void>('scrollTo', {
      'x': position.dx,
      'y': position.dy,
      'animated': animated,
    });
  }

  Future<Uint8List> createWebArchive() async =>
      (await _send<Uint8List>('webArchive'))!;

  /// Replaces this view's WebKit content blocking rules. An empty list clears
  /// them. Invalid rules leave the last successfully installed list active.
  Future<void> setContentBlockers(List<Map<String, Object?>> rules) =>
      _send<void>('contentBlockers', rules);
}
