import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:onegtwogoe/browser.dart';
import 'package:onegtwogoe/wwvv_webview.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('child window keeps its opener and closes independently', (
    tester,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.headers.contentType = ContentType.html;
      request.response.write(
        request.uri.path == '/parent'
            ? '<!doctype html><title>Parent</title><a id="open" href="/child" target="wwvvTest">Open</a>'
            : '<!doctype html><title>Child</title>',
      );
      await request.response.close();
    });

    await tester.pumpWidget(const BrowserApp());
    List<WwvvWebViewController> views() => tester
        .widgetList<WwvvWebView>(find.byType(WwvvWebView, skipOffstage: false))
        .map((view) => view.controller)
        .toList();
    Future<void> waitFor(String step, bool Function() condition) async {
      final deadline = Stopwatch()..start();
      while (!condition()) {
        if (deadline.elapsed > const Duration(seconds: 20)) {
          fail('Timed out: $step; pages: ${views().map((v) => v.value.url)}');
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    final parent = views().single;
    await waitFor('parent ready', () => parent.value.ready);
    await parent.load(Uri.http('localhost:${server.port}', '/parent'));
    await waitFor('parent loaded', () => parent.value.title == 'Parent');
    await parent.evaluateJavaScript(
      "document.getElementById('open').click(); true",
    );
    await waitFor('child opened', () => views().length == 2);
    final child = views().firstWhere((view) => !identical(view, parent));
    await waitFor('child loaded', () => child.value.title == 'Child');
    expect(
      await child.evaluateJavaScript('window.opener.document.title'),
      'Parent',
    );

    await child.evaluateJavaScript('setTimeout(() => window.close(), 0); true');
    await waitFor('child closed', () => views().length == 1);
    expect(views().single, same(parent));
    expect(await parent.evaluateJavaScript('document.title'), 'Parent');
  });
}
