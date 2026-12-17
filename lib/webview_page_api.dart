part of 'wwvv_webview.dart';

enum WwvvNavigationType { link, form, backForward, reload, formResubmit, other }

class WwvvNavigationRequest {
  WwvvNavigationRequest._(Map<Object?, Object?> data)
    : url = Uri.parse(data['url'] as String),
      method = data['method'] as String,
      isMainFrame = data['mainFrame'] as bool,
      opensNewWindow = data['newWindow'] as bool,
      type = switch (data['type']) {
        0 => WwvvNavigationType.link,
        1 => WwvvNavigationType.form,
        2 => WwvvNavigationType.backForward,
        3 => WwvvNavigationType.reload,
        4 => WwvvNavigationType.formResubmit,
        _ => WwvvNavigationType.other,
      };

  final Uri url;
  final String method;
  final bool isMainFrame;
  final bool opensNewWindow;
  final WwvvNavigationType type;
}

typedef WwvvNavigationHandler = FutureOr<bool> Function(
  WwvvNavigationRequest request,
);
typedef WwvvJavaScriptHandler = FutureOr<Object?> Function(
  Uri origin,
  List<Object?> arguments,
);

enum WwvvScriptTime { documentStart, documentEnd }

class _WebViewPageApi {
  MethodChannel? _active;
  final handlers =
      <String, ({Set<String> origins, WwvvJavaScriptHandler callback})>{};
  final scripts = <String, Map<String, Object?>>{};
  WwvvNavigationHandler? navigation;
  void Function(Uri?)? loadStart;
  void Function(Uri?)? loadStop;
  void Function(Uri?, String)? loadError;
  void Function(Uri, int, bool)? httpError;

  Future<void> attach(MethodChannel channel) async {
    _active = channel;
    await Future.wait([
      if (navigation != null) configure('policy', true),
      for (final entry in handlers.entries)
        configure('addHandler', {
          'name': entry.key,
          'origins': entry.value.origins.toList(),
        }),
      for (final script in scripts.values) configure('addScript', script),
    ]);
  }

  void detach(MethodChannel? channel) {
    if (channel == null || !identical(channel, _active)) return;
    _active = null;
    channel.invokeMethod<void>('page.reset').ignore();
  }

  Future<void> configure(String method, Object? args) async {
    await _active?.invokeMethod<void>('page.$method', args);
  }

  bool accepts(String method) => method.startsWith('page.');

  Future<Object?> handle(MethodCall call) async {
    final data = call.arguments as Map<Object?, Object?>;
    switch (call.method) {
      case 'page.message':
        final host = _active;
        final name = data['name'] as String;
        final origin = Uri.parse(data['origin'] as String);
        final handler = handlers[name];
        if (host == null ||
            handler == null ||
            !handler.origins.contains(origin.origin)) {
          throw PlatformException(code: 'handler_unavailable');
        }
        final result = await handler.callback(
          origin,
          List<Object?>.of(data['args'] as List),
        );
        if (!identical(_active, host) ||
            !identical(handler.callback, handlers[name]?.callback)) {
          throw PlatformException(code: 'handler_detached');
        }
        return result;
      case 'page.navigation':
        final host = _active;
        final callback = navigation;
        if (host == null || callback == null) return false;
        final allow = await callback(WwvvNavigationRequest._(data));
        return identical(_active, host) &&
            identical(navigation, callback) &&
            allow;
      case 'page.lifecycle':
        final url = data['url'] is String
            ? Uri.tryParse(data['url'] as String)
            : null;
        switch (data['kind']) {
          case 'start':
            loadStart?.call(url);
          case 'stop':
            loadStop?.call(url);
          case 'error':
            loadError?.call(url, data['error'] as String? ?? '');
        }
      case 'page.httpError':
        httpError?.call(
          Uri.parse(data['url'] as String),
          data['status'] as int,
          data['mainFrame'] as bool,
        );
      default:
        throw MissingPluginException('Unknown page method: ${call.method}');
    }
    return null;
  }
}

/// Callbacks and scripts belong to this controller and can be set before the view is mounted.
extension WwvvPageApi on WwvvWebViewController {
  /// Return true to allow a navigation. A policy error or timeout cancels that request.
  Future<void> setNavigationHandler(WwvvNavigationHandler? callback) {
    _pageApi.navigation = callback;
    return _pageApi.configure('policy', callback != null);
  }

  /// Exposes a Promise at window.wwvv.callHandler(name, ...args) to listed main-frame origins.
  /// Callback arguments and results must be JSON-compatible.
  Future<void> addJavaScriptHandler(
    String name, {
    required Set<Uri> allowedOrigins,
    required WwvvJavaScriptHandler handler,
  }) async {
    if (name.isEmpty || allowedOrigins.isEmpty) {
      throw ArgumentError(
        'Provide a handler name and at least one website origin.',
      );
    }
    final origins = <String>{};
    for (final uri in allowedOrigins) {
      if (!WwvvWebViewController._isWebAddress(uri) ||
          uri.userInfo.isNotEmpty ||
          (uri.path.isNotEmpty && uri.path != '/') ||
          uri.hasQuery ||
          uri.hasFragment) {
        throw ArgumentError.value(
          uri,
          'allowedOrigins',
          'Expected a website origin.',
        );
      }
      origins.add(uri.origin);
    }
    _pageApi.handlers[name] = (origins: origins, callback: handler);
    await _pageApi.configure('addHandler', {
      'name': name,
      'origins': origins.toList(),
    });
  }

  Future<void> removeJavaScriptHandler(String name) {
    _pageApi.handlers.remove(name);
    return _pageApi.configure('removeHandler', name);
  }

  /// Installs or replaces a named script for subsequent documents.
  Future<void> addUserScript(
    String name,
    String source, {
    WwvvScriptTime at = WwvvScriptTime.documentStart,
    bool mainFrameOnly = true,
  }) {
    if (name.isEmpty) throw ArgumentError.value(name, 'name');
    final args = <String, Object?>{
      'name': name,
      'source': source,
      'start': at == WwvvScriptTime.documentStart,
      'mainFrameOnly': mainFrameOnly,
    };
    _pageApi.scripts[name] = args;
    return _pageApi.configure('addScript', args);
  }

  Future<void> removeUserScript(String name) {
    _pageApi.scripts.remove(name);
    return _pageApi.configure('removeScript', name);
  }

  set onLoadStart(void Function(Uri?)? callback) =>
      _pageApi.loadStart = callback;
  set onLoadStop(void Function(Uri?)? callback) => _pageApi.loadStop = callback;
  set onLoadError(void Function(Uri?, String)? callback) =>
      _pageApi.loadError = callback;
  set onHttpError(void Function(Uri, int, bool)? callback) =>
      _pageApi.httpError = callback;
}
