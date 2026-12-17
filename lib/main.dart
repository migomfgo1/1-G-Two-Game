import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'wwvv_webview.dart';

void main() => runApp(const MyApp());

const _background = Color(0xff0b0b0d);

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '1G Two Game',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(),
      home: const AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: _background,
          resizeToAvoidBottomInset: true,
          body: SafeArea(child: _LocalApp()),
        ),
      ),
    );
  }
}

class _LocalApp extends StatefulWidget {
  const _LocalApp();

  @override
  State<_LocalApp> createState() => _LocalAppState();
}

class _LocalAppState extends State<_LocalApp> {
  final _controller = WwvvWebViewController(
    settings: const WwvvWebViewSettings(
      bundledApp: true,
      backForwardGestures: false,
      linkPreview: false,
    ),
  );
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _controller.onLoadError = (_, message) => _showError(message);
    _controller.addListener(_whenReady);
  }

  void _whenReady() {
    if (!_controller.value.ready) return;
    _controller.removeListener(_whenReady);
    _load();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      await _controller.loadAsset('assets/web/index.html');
    } on Exception catch (error) {
      _showError(error.toString());
    }
  }

  void _showError(String message) {
    debugPrint('WebView: $message');
    if (mounted) setState(() => _failed = true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        WwvvWebView(controller: _controller),
        if (_failed)
          ColoredBox(
            color: _background,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Couldn’t open the app'),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _load,
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
