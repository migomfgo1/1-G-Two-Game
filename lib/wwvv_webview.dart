import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

part 'webview_controls.dart';
part 'webview_data_tools.dart';
part 'webview_page_api.dart';

const _viewType = 'wwvv/webview';

@immutable
class WwvvWebViewState {
  const WwvvWebViewState({
    this.ready = false,
    this.url = '',
    this.title = '',
    this.canGoBack = false,
    this.canGoForward = false,
    this.isLoading = false,
    this.progress = 0,
    this.error,
  });

  factory WwvvWebViewState._fromMap(Map<Object?, Object?> data) {
    return WwvvWebViewState(
      ready: true,
      url: data['url'] as String,
      title: data['title'] as String,
      canGoBack: data['canGoBack'] as bool,
      canGoForward: data['canGoForward'] as bool,
      isLoading: data['isLoading'] as bool,
      progress: (data['progress'] as num).toDouble().clamp(0, 1),
      error: data['error'] as String?,
    );
  }

  final bool ready;
  final String url;
  final String title;
  final bool canGoBack;
  final bool canGoForward;
  final bool isLoading;
  final double progress;
  final String? error;
}

/// Controls one mounted [WwvvWebView]. Wait for [WwvvWebViewState.ready]
/// before issuing navigation commands. Dispose the controller with its owner.
class WwvvWebViewController extends ChangeNotifier
    implements ValueListenable<WwvvWebViewState> {
  WwvvWebViewController({
    this.settings = const WwvvWebViewSettings(),
    this.windowId,
    this.onCreateWindow,
    this.onCloseWindow,
  });

  final WwvvWebViewSettings settings;
  final int? windowId;
  final void Function(int windowId)? onCreateWindow;
  final VoidCallback? onCloseWindow;
  final _pageApi = _WebViewPageApi();
  MethodChannel? _channel;
  WwvvWebViewState _value = const WwvvWebViewState();

  @override
  WwvvWebViewState get value => _value;

  void _update(Map<Object?, Object?> data) {
    _value = WwvvWebViewState._fromMap(data);
    notifyListeners();
  }

  Future<void> _attach(int id) async {
    if (_channel != null) {
      throw StateError('A WwvvWebViewController can control only one view.');
    }
    final channel = MethodChannel('$_viewType/$id');
    _channel = channel;
    var receivedState = false;
    channel.setMethodCallHandler((call) async {
      if (!identical(_channel, channel)) return null;
      if (_pageApi.accepts(call.method)) return _pageApi.handle(call);
      if (call.method == 'createWindow') {
        final callback = onCreateWindow;
        if (callback == null) return false;
        callback(call.arguments as int);
        return true;
      }
      if (call.method == 'closeWindow') {
        onCloseWindow?.call();
        return null;
      }
      if (call.method == 'state') {
        receivedState = true;
        _update(call.arguments as Map<Object?, Object?>);
      }
    });
    await _pageApi.attach(channel);
    if (!identical(_channel, channel)) return;
    final initial = await channel.invokeMapMethod<Object?, Object?>('getState');
    if (identical(_channel, channel) && !receivedState && initial != null) {
      _update(initial);
    }
  }

  void _detach() {
    _pageApi.detach(_channel);
    _channel?.setMethodCallHandler(null);
    _channel = null;
    _value = const WwvvWebViewState();
    // Widget disposal and controller replacement can happen during a build.
    if (hasListeners) {
      scheduleMicrotask(() {
        if (_channel == null && hasListeners) notifyListeners();
      });
    }
  }

  Future<T?> _send<T>(String command, [Object? argument]) async {
    final channel = _channel;
    if (channel == null || !value.ready) {
      throw StateError('WebView is not ready.');
    }
    return channel.invokeMethod<T>(command, argument);
  }

  static bool _isWebAddress(Uri address) =>
      (address.scheme == 'https' || address.scheme == 'http') &&
      address.host.isNotEmpty;

  Future<void> load(Uri address) async {
    if (!_isWebAddress(address)) {
      throw ArgumentError.value(address, 'address', 'Expected an HTTP(S) URL.');
    }
    await _send<void>('load', address.toString());
  }

  /// Loads a bundled HTML file and grants WebKit read access to assets/web/.
  Future<void> loadAsset(String asset) async {
    if (!RegExp(r'^assets/web/[A-Za-z0-9_-][A-Za-z0-9_.-]*\.html$')
        .hasMatch(asset)) {
      throw ArgumentError.value(
        asset,
        'asset',
        'Expected HTML in assets/web/.',
      );
    }
    await _send<void>('loadAsset', asset);
  }

  /// Displays an HTML document. [baseUrl] resolves its relative links.
  Future<void> loadHtml(String html, {Uri? baseUrl}) async {
    if (baseUrl != null && !_isWebAddress(baseUrl)) {
      throw ArgumentError.value(baseUrl, 'baseUrl', 'Expected an HTTP(S) URL.');
    }
    await _send<void>('loadHtml', {
      'html': html,
      'baseUrl': baseUrl?.toString(),
    });
  }

  /// Runs app-supplied JavaScript in the current page and returns its result.
  Future<Object?> evaluateJavaScript(String script) =>
      _send<Object>('evaluateJavaScript', script);

  Future<void> goBack() => _send<void>('back');
  Future<void> goForward() => _send<void>('forward');
  Future<void> reload() => _send<void>('reload');
  Future<void> stop() => _send<void>('stop');

  @override
  void dispose() {
    _detach();
    super.dispose();
  }
}

/// Embeds the project's native WKWebView in the Flutter widget tree.
class WwvvWebView extends StatefulWidget {
  const WwvvWebView({super.key, required this.controller});

  final WwvvWebViewController controller;

  @override
  State<WwvvWebView> createState() => _WwvvWebViewState();
}

class _WwvvWebViewState extends State<WwvvWebView> {
  int? _viewId;

  @override
  void didUpdateWidget(WwvvWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller && _viewId != null) {
      oldWidget.controller._detach();
      _viewId = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return UiKitView(
      key: ObjectKey(controller),
      viewType: _viewType,
      creationParamsCodec: const StandardMessageCodec(),
      creationParams: {
        'windowId': widget.controller.windowId,
        'supportsWindows': widget.controller.onCreateWindow != null,
        'settings': widget.controller.settings._toMap(),
      },
      gestureRecognizers: {
        Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
      },
      onPlatformViewCreated: (id) {
        if (!mounted || !identical(widget.controller, controller)) return;
        _viewId = id;
        controller._attach(id);
      },
    );
  }

  @override
  void dispose() {
    if (_viewId != null) widget.controller._detach();
    super.dispose();
  }
}
