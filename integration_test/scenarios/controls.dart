import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:onegtwogoe/wwvv_webview.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'request options, navigation history, view controls and content rules',
    (tester) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <String>[];
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        requests.add(
          '${request.method} ${request.uri.path} ${request.headers.value("X-Example")} $body',
        );
        request.response.headers.contentType = ContentType.html;
        request.response.write(
          '<!doctype html><meta name="viewport" content="width=device-width">'
          '<title>${request.uri.path}</title><div style="height:4000px">Hello</div>'
          '<p id="hidden">Content</p>',
        );
        await request.response.close();
      });
      final view = WwvvWebViewController(
        settings: const WwvvWebViewSettings(
          incognito: true,
          userAgent: 'WWVV-Test',
        ),
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: WwvvWebView(controller: view),
        ),
      );
      Future<void> waitFor(String what, bool Function() check) async {
        final clock = Stopwatch()..start();
        while (!check()) {
          if (clock.elapsed > const Duration(seconds: 20)) {
            fail('Timed out waiting for $what: ${view.value.error}');
          }
          await tester.pump(const Duration(milliseconds: 60));
        }
      }

      await waitFor('native view', () => view.value.ready);
      final site = Uri.http('localhost:${server.port}');
      await view.setContentBlockers([
        {
          'trigger': {'url-filter': '.*'},
          'action': {'type': 'css-display-none', 'selector': '#hidden'},
        },
      ]);
      await view.loadRequest(
        site.resolve('/form'),
        method: 'POST',
        headers: {'X-Example': 'header'},
        body: Uint8List.fromList(utf8.encode('payload')),
      );
      await waitFor(
        'form',
        () => view.value.title == '/form' && !view.value.isLoading,
      );
      expect(requests, contains('POST /form header payload'));
      expect(
        await view.callAsyncJavaScript(
          'return await Promise.resolve(a + b);',
          arguments: {'a': 2, 'b': 3},
        ),
        5,
      );
      expect(await view.evaluateJavaScript('navigator.userAgent'), 'WWVV-Test');
      expect(
        await view.evaluateJavaScript(
          'getComputedStyle(document.getElementById("hidden")).display',
        ),
        'none',
      );
      await view.scrollTo(const Offset(0, 100));
      expect((await view.getScrollPosition()).dy, closeTo(100, 1));
      expect(await view.createWebArchive(), isNotEmpty);
      await view.setContentBlockers([]);
      await view.setUserAgent('WWVV-Next');
      await view.setPageZoom(1.25);
      await view.load(site.resolve('/next'));
      await waitFor(
        'next',
        () => view.value.title == '/next' && !view.value.isLoading,
      );
      expect(await view.evaluateJavaScript('navigator.userAgent'), 'WWVV-Next');
      expect(
        await view.evaluateJavaScript(
          'getComputedStyle(document.getElementById("hidden")).display',
        ),
        isNot('none'),
      );
      final history = await view.getHistory();
      expect(history.map((e) => e.url.path), ['/form', '/next']);
      expect(history.first.offset, -1);
      expect(await view.goToHistoryOffset(20), isFalse);
      expect(await view.goToHistoryOffset(-1), isTrue);
      await waitFor(
        'history navigation',
        () => view.value.url == site.resolve('/form').toString(),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      view.dispose();
    },
  );
}
