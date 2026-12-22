import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'diary_config.dart';
import 'wwvv_webview.dart';

void main() => runApp(const MyApp());

const _background = Color(0xff0b0b0d);
const _localDiary = 'assets/web/index.html';
final _diaryWebsite = Uri.parse('https://1gtwogame.cloud/');

class MyApp extends StatelessWidget {
  const MyApp({
    super.key,
    this.loadConfig = fetchAppConfig,
    this.startLocally = false,
  });

  final Future<AppConfig> Function()? loadConfig;
  final bool startLocally;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '1G Two Game',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(),
      home: _DiaryView(loadConfig, startLocally),
    );
  }
}

class _DiaryView extends StatefulWidget {
  const _DiaryView(this.loadConfig, this.startLocally);
  final Future<AppConfig> Function()? loadConfig;
  final bool startLocally;

  @override
  State<_DiaryView> createState() => _DiaryViewState();
}

class _DiaryViewState extends State<_DiaryView> {
  final _controller = WwvvWebViewController(
    settings: const WwvvWebViewSettings(
      bundledApp: true,
      allowExternalHttps: true,
      linkPreview: false,
    ),
  );
  bool _failed = false;
  bool _loading = true;
  bool _webKitLoading = false;
  Timer? _hideLoader;
  late final Future<AppConfig?> _config;
  WebViewConfig? _webConfig;

  @override
  void initState() {
    super.initState();
    _config = _loadConfig();
    _controller.onLoadStart = (_) => _beginLoading();
    _controller.onLoadStop = (page) {
      _finishLoading(local: page?.isScheme('file') ?? false);
      unawaited(_applyConfig(page));
    };
    _controller.onLoadError = (_, message) => _showError(message);
    _controller.onHttpError = (url, status, mainFrame) {
      if (mainFrame && url == _diaryWebsite) _showError('HTTP $status');
    };
    _controller.addListener(_whenReady);
  }

  void _beginLoading() {
    _hideLoader?.cancel();
    if (mounted && !_loading) setState(() => _loading = true);
  }

  void _finishLoading({bool local = false}) {
    if (!mounted || !_loading) return;
    _hideLoader?.cancel();
    if (local) {
      setState(() => _loading = false);
      return;
    }
    // A meta refresh can start just after the previous document finishes.
    _hideLoader = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _loading = false);
    });
  }

  void _observeLoading() {
    // WebKit can cancel a navigation without a stop or error callback.
    final active = _controller.value.isLoading;
    if (active == _webKitLoading) return;
    _webKitLoading = active;
    if (active) {
      _beginLoading();
    } else {
      _finishLoading();
    }
  }

  Future<AppConfig?> _loadConfig() async {
    try {
      return await widget.loadConfig?.call();
    } on Exception catch (error) {
      debugPrint('Using built-in diary settings (${error.runtimeType}).');
      return null;
    }
  }

  Future<void> _applyConfig(Uri? page) async {
    if (page == null) return;
    final local = page.isScheme('file') && page.path.endsWith('/$_localDiary');
    final online =
        page.isScheme('https') &&
        page.origin == _diaryWebsite.origin &&
        page.path == _diaryWebsite.path;
    if (!local && !online) return;
    final config = await _config;
    if (!mounted || config is! DiaryConfig || !_controller.value.ready) return;
    try {
      await _controller.callAsyncJavaScript(
        '''
        const diary = location.protocol === 'file:' && location.pathname.endsWith('/assets/web/index.html');
        const home = location.origin === siteOrigin && location.pathname === '/';
        if ((diary || home) && typeof window.applyDiaryConfig === 'function') {
          return window.applyDiaryConfig(config);
        }
        return false;
        ''',
        arguments: {
          'config': config.toJson(),
          'siteOrigin': _diaryWebsite.origin,
        },
      );
    } on PlatformException catch (error) {
      debugPrint('Could not apply diary settings (${error.code}).');
    }
  }

  Future<void> _whenReady() async {
    if (!_controller.value.ready) return;
    _controller.removeListener(_whenReady);
    _controller.addListener(_observeLoading);
    // Install the UA before the first navigation so no reload is needed.
    final config = await _config;
    if (!mounted) return;
    if (config is WebViewConfig) {
      setState(() => _webConfig = config);
      if (config.userAgent case final agent?) {
        try {
          await _controller.setUserAgent(agent);
        } on PlatformException catch (error) {
          debugPrint('Using default WebKit User-Agent (${error.code}).');
        }
      }
    }
    if (mounted) await _load(local: widget.startLocally);
  }

  Future<void> _load({bool local = false}) async {
    _beginLoading();
    if (_failed) setState(() => _failed = false);
    try {
      if (local) {
        await _controller.loadAsset(_localDiary);
      } else {
        await _controller.load(_diaryWebsite);
      }
    } on Exception catch (error) {
      _showError(error.toString());
    }
  }

  void _showError(String message) {
    debugPrint('WebView: $message');
    _hideLoader?.cancel();
    if (mounted) {
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  void dispose() {
    _hideLoader?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final config = _webConfig;
    final insets = config?.safeArea ?? true;
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final argb = dark ? config?.darkBackground : config?.lightBackground;
    final color = _failed || argb == null ? _background : Color(argb);
    final darkBackground =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: darkBackground
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: color,
        body: Stack(
          fit: StackFit.expand,
          children: [
            SafeArea(
              left: insets,
              top: insets,
              right: insets,
              bottom: insets,
              child: WwvvWebView(controller: _controller),
            ),
            if (_failed)
              _errorView()
            else if (config != null && config.backButtonHosts.isNotEmpty)
              Positioned(left: 0, top: 0, child: _backButton(config)),
            if (_loading && !_failed) _pageLoader,
          ],
        ),
      ),
    );
  }

  Widget _backButton(WebViewConfig config) {
    return ValueListenableBuilder<WwvvWebViewState>(
      valueListenable: _controller,
      builder: (context, page, _) {
        if (!config.showBackFor(page.url)) {
          return const SizedBox.shrink();
        }
        // Keep the control clear of the notch even with an edge-to-edge page.
        return SafeArea(
          right: false,
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Material(
              color: const Color(0xe61b1b1f),
              shape: const CircleBorder(),
              elevation: 3,
              child: IconButton(
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                color: Colors.white,
                disabledColor: Colors.white54,
                onPressed: page.canGoBack ? _controller.goBack : null,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _errorView() {
    return ColoredBox(
      color: _background,
      child: SafeArea(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Couldn’t open the app'),
              const SizedBox(height: 16),
              FilledButton(onPressed: _load, child: const Text('Try again')),
              TextButton(
                onPressed: () => _load(local: true),
                child: const Text('Open local diary'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const _pageLoader = IgnorePointer(
  child: Center(
    child: DecoratedBox(
      key: Key('page-loader'),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Color(0xe61b1b1f),
        boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 12)],
      ),
      child: Padding(
        padding: EdgeInsets.all(14),
        child: SizedBox.square(
          dimension: 32,
          child: CircularProgressIndicator(
            color: Color(0xffff2035),
            backgroundColor: Colors.white24,
            strokeWidth: 3,
            strokeCap: StrokeCap.round,
            semanticsLabel: 'Loading page',
          ),
        ),
      ),
    ),
  ),
);
