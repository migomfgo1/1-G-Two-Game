import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'wwvv_webview.dart';

void main() => runApp(const BrowserApp());

/// Resolves addresses entered by the user. A bare host opens over HTTPS.
Uri? webAddress(String input) {
  final text = input.trim();
  if (text.isEmpty || RegExp(r'[\x00-\x1f\x7f\\]').hasMatch(text)) {
    return null;
  }

  final explicitScheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*://').hasMatch(text);
  final candidate = explicitScheme ? text : 'https://$text';
  final uri = Uri.tryParse(candidate);
  if (uri == null || !{'https', 'http'}.contains(uri.scheme)) return null;

  try {
    final host = Uri.decodeComponent(uri.host);
    if (host.isEmpty || RegExp(r'[\s/\\%?#@\x00-\x1f\x7f]').hasMatch(host)) {
      return null;
    }
    if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) return null;
    if (!explicitScheme &&
        (uri.userInfo.isNotEmpty ||
            !(host == 'localhost' ||
                host.contains('.') ||
                host.contains(':')))) {
      return null;
    }
  } on FormatException {
    return null;
  }
  return uri;
}

class BrowserApp extends StatelessWidget {
  const BrowserApp({super.key});

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness brightness) => ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff276a66),
        brightness: brightness,
      ),
      visualDensity: VisualDensity.standard,
    );
    return MaterialApp(
      title: '1G Two Game',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: const _BrowserPage(),
    );
  }
}

class _BrowserPage extends StatefulWidget {
  const _BrowserPage();

  @override
  State<_BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<_BrowserPage> {
  final _tabs = <WwvvWebViewController>[];
  late WwvvWebViewController _browser;
  bool _showTabs = false;
  bool _showFind = false;
  bool? _found;
  final _query = TextEditingController();
  final _address = TextEditingController();
  final _addressFocus = FocusNode();
  String? _inputError;

  @override
  void initState() {
    super.initState();
    _browser = _makeTab();
    _tabs.add(_browser);
    _addressFocus.addListener(_focusChanged);
  }

  WwvvWebViewController _makeTab([int? windowId]) {
    late final WwvvWebViewController tab;
    tab = WwvvWebViewController(
      windowId: windowId,
      onCreateWindow: _openTab,
      onCloseWindow: () => _closeTab(tab),
    )..addListener(_syncAddress);
    return tab;
  }

  void _selectTab(WwvvWebViewController tab) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _browser = tab;
      _showTabs = false;
      _showFind = false;
      _found = null;
      _inputError = null;
      _query.clear();
      _address.text = tab.value.url;
    });
  }

  void _openTab([int? windowId]) {
    if (!mounted) return;
    final tab = _makeTab(windowId);
    _tabs.add(tab);
    _selectTab(tab);
  }

  void _closeTab(WwvvWebViewController tab) {
    final index = _tabs.indexOf(tab);
    if (!mounted || index == -1) return;
    final wasActive = identical(tab, _browser);
    tab.removeListener(_syncAddress);
    _tabs.removeAt(index);
    if (_tabs.isEmpty) _tabs.add(_makeTab());
    if (wasActive) {
      _selectTab(_tabs[index == 0 ? 0 : index - 1]);
    } else {
      setState(() {});
    }
    // Let the platform-view widget detach its channel before releasing the owner.
    WidgetsBinding.instance.addPostFrameCallback((_) => tab.dispose());
  }

  Future<void> _find({bool backwards = false}) async {
    final query = _query.text;
    final tab = _browser;
    if (query.isEmpty) return;
    await _run(() async {
      final match = await tab.findText(query, backwards: backwards);
      if (mounted &&
          _showFind &&
          identical(tab, _browser) &&
          query == _query.text) {
        setState(() => _found = match);
      }
    });
  }

  Widget _tabList() {
    return SafeArea(
      child: Column(
        children: [
          ListTile(
            title: const Text('Tabs'),
            leading: IconButton(
              tooltip: 'Back to page',
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => setState(() => _showTabs = false),
            ),
            trailing: IconButton(
              key: const ValueKey('new-tab'),
              tooltip: 'New tab',
              icon: const Icon(Icons.add),
              onPressed: () => _openTab(),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: _tabs.length,
              itemBuilder: (context, index) {
                final tab = _tabs[index];
                return ValueListenableBuilder<WwvvWebViewState>(
                  valueListenable: tab,
                  builder: (context, state, _) => ListTile(
                    selected: identical(tab, _browser),
                    title: Text(
                      state.title.isNotEmpty
                          ? state.title
                          : state.url.isNotEmpty
                          ? state.url
                          : 'New tab',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: state.title.isNotEmpty && state.url.isNotEmpty
                        ? Text(
                            state.url,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : null,
                    onTap: () => _selectTab(tab),
                    trailing: IconButton(
                      tooltip: 'Close tab',
                      icon: const Icon(Icons.close),
                      onPressed: () => _closeTab(tab),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _syncAddress() {
    final url = _browser.value.url;
    if (!_addressFocus.hasFocus && _address.text != url) {
      _address.value = TextEditingValue(
        text: url,
        selection: TextSelection.collapsed(offset: url.length),
      );
    }
  }

  void _focusChanged() {
    if (!_addressFocus.hasFocus) _syncAddress();
    setState(() => _inputError = null);
  }

  Future<void> _submit(String text) async {
    final uri = webAddress(text);
    if (uri == null) {
      _addressFocus.requestFocus();
      setState(() => _inputError = 'Enter a web address, such as example.com');
      return;
    }
    if (!_browser.value.ready) {
      setState(() => _inputError = 'Please wait while the browser starts.');
      return;
    }
    _addressFocus.unfocus();
    await _run(() => _browser.load(uri));
  }

  Future<void> _run(Future<void> Function() command) async {
    try {
      await command();
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.message ?? 'Couldn’t complete this action.'),
        ),
      );
    }
  }

  @override
  void dispose() {
    for (final tab in _tabs) {
      tab.removeListener(_syncAddress);
      tab.dispose();
    }
    _query.dispose();
    _addressFocus.removeListener(_focusChanged);
    _addressFocus.dispose();
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      backgroundColor: colors.surface,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: _showTabs,
            child: SafeArea(
              child: ValueListenableBuilder<WwvvWebViewState>(
                valueListenable: _browser,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    for (final tab in _tabs)
                      Offstage(
                        key: ObjectKey(tab),
                        offstage: !identical(tab, _browser),
                        child: WwvvWebView(controller: tab),
                      ),
                  ],
                ),
                builder: (context, page, webView) {
                  final empty =
                      page.url.isEmpty && !page.isLoading && page.error == null;
                  final title = page.title.isNotEmpty
                      ? page.title
                      : Uri.tryParse(page.url)?.host ?? '';
                  return Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                        child: TextField(
                          key: const ValueKey('browser-address'),
                          controller: _address,
                          focusNode: _addressFocus,
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.go,
                          autocorrect: false,
                          enableSuggestions: false,
                          selectAllOnFocus: true,
                          onTapOutside: (_) => _addressFocus.unfocus(),
                          onEditingComplete: () {},
                          onSubmitted: _submit,
                          onChanged: (_) {
                            if (_inputError != null) {
                              setState(() => _inputError = null);
                            }
                          },
                          decoration: InputDecoration(
                            hintText: 'Web address',
                            prefixIcon: const Icon(
                              Icons.language_rounded,
                              size: 20,
                            ),
                            errorText: _inputError,
                            filled: true,
                            fillColor: colors.surfaceContainerHigh,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide.none,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            suffixIcon: _addressFocus.hasFocus
                                ? IconButton(
                                    tooltip: 'Go',
                                    onPressed: () => _submit(_address.text),
                                    icon: const Icon(
                                      Icons.arrow_forward_rounded,
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ),
                      if (_showFind)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  key: const ValueKey('browser-find-query'),
                                  autofocus: true,
                                  controller: _query,
                                  textInputAction: TextInputAction.search,
                                  decoration: InputDecoration(
                                    hintText: 'Find on page',
                                    errorText: _found == false
                                        ? 'No matches'
                                        : null,
                                  ),
                                  onChanged: (_) {
                                    if (_found != null) {
                                      setState(() => _found = null);
                                    }
                                  },
                                  onSubmitted: (_) => _find(),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Previous match',
                                icon: const Icon(Icons.expand_less),
                                onPressed: () => _find(backwards: true),
                              ),
                              IconButton(
                                tooltip: 'Next match',
                                icon: const Icon(Icons.expand_more),
                                onPressed: _find,
                              ),
                              IconButton(
                                tooltip: 'Close search',
                                icon: const Icon(Icons.close),
                                onPressed: () => setState(() {
                                  _showFind = false;
                                  _found = null;
                                }),
                              ),
                            ],
                          ),
                        ),
                      SizedBox(
                        height: 2,
                        child: page.isLoading
                            ? LinearProgressIndicator(
                                value: page.progress > 0 ? page.progress : null,
                                semanticsLabel: 'Loading page',
                              )
                            : null,
                      ),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ExcludeSemantics(
                              excluding: empty || page.error != null,
                              child: webView!,
                            ),
                            if (empty || page.error != null)
                              ColoredBox(
                                color: colors.surface,
                                child: Center(
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.all(24),
                                    child: page.error != null
                                        ? Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.link_off_rounded,
                                                size: 32,
                                                color: colors.onSurfaceVariant,
                                              ),
                                              const SizedBox(height: 12),
                                              Text(
                                                'Couldn’t load the page',
                                                textAlign: TextAlign.center,
                                                style:
                                                    theme.textTheme.titleLarge,
                                              ),
                                              const SizedBox(height: 8),
                                              Text(
                                                page.error!,
                                                textAlign: TextAlign.center,
                                                style:
                                                    theme.textTheme.bodyMedium,
                                              ),
                                              const SizedBox(height: 16),
                                              FilledButton(
                                                key: const ValueKey(
                                                  'browser-retry',
                                                ),
                                                onPressed: () =>
                                                    _run(_browser.reload),
                                                child: const Text('Try again'),
                                              ),
                                            ],
                                          )
                                        : TextButton.icon(
                                            onPressed:
                                                _addressFocus.requestFocus,
                                            icon: const Icon(
                                              Icons.public_rounded,
                                            ),
                                            label: const Text(
                                              'Enter a web address',
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Divider(height: 1, color: colors.outlineVariant),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        child: Row(
                          children: [
                            IconButton(
                              key: const ValueKey('browser-back'),
                              tooltip: 'Back',
                              onPressed: page.canGoBack
                                  ? () => _run(_browser.goBack)
                                  : null,
                              icon: const Icon(
                                Icons.arrow_back_ios_new_rounded,
                                size: 20,
                              ),
                            ),
                            IconButton(
                              key: const ValueKey('browser-forward'),
                              tooltip: 'Forward',
                              onPressed: page.canGoForward
                                  ? () => _run(_browser.goForward)
                                  : null,
                              icon: const Icon(
                                Icons.arrow_forward_ios_rounded,
                                size: 20,
                              ),
                            ),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Find on page',
                              icon: const Icon(Icons.search_rounded),
                              onPressed: empty
                                  ? null
                                  : () =>
                                        setState(() => _showFind = !_showFind),
                            ),
                            IconButton(
                              key: const ValueKey('browser-tabs'),
                              tooltip: 'Tabs (${_tabs.length})',
                              icon: const Icon(Icons.tab_rounded),
                              onPressed: () {
                                FocusManager.instance.primaryFocus?.unfocus();
                                setState(() => _showTabs = true);
                              },
                            ),
                            IconButton(
                              key: const ValueKey('browser-reload'),
                              tooltip: page.isLoading ? 'Stop' : 'Reload',
                              onPressed: page.isLoading
                                  ? () => _run(_browser.stop)
                                  : empty
                                  ? null
                                  : () => _run(_browser.reload),
                              icon: Icon(
                                page.isLoading
                                    ? Icons.close_rounded
                                    : Icons.refresh_rounded,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          if (_showTabs) _tabList(),
        ],
      ),
    );
  }
}
