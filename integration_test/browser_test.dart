import 'dart:io';

import 'package:flutter/widgets.dart' show Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:onegtwogoe/browser.dart';
import 'package:onegtwogoe/wwvv_webview.dart';

import 'scenarios/controls.dart' as controls;
import 'scenarios/data_tools.dart' as data_tools;
import 'scenarios/page_api.dart' as page_api;
import 'scenarios/windows.dart' as windows;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('WKWebView loads pages, runs JavaScript and navigates history', (
    tester,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final visits = <String, int>{};
    server.listen((request) async {
      final path = request.uri.path;
      if (path != '/first' && path != '/second') {
        request.response.statusCode = HttpStatus.notFound;
      } else {
        final count = visits.update(path, (n) => n + 1, ifAbsent: () => 1);
        request.response.headers
          ..contentType = ContentType.html
          ..set(HttpHeaders.cacheControlHeader, 'no-store');
        request.response.write('''
<!doctype html><meta charset="utf-8"><title>Loading</title>
<h1>${path.substring(1)}</h1>
<script>document.title = '${path.substring(1)} ready $count';</script>
''');
      }
      await request.response.close();
    });

    tester.testTextInput.register();
    addTearDown(tester.testTextInput.unregister);
    await tester.pumpWidget(const BrowserApp());
    final controller = tester
        .widget<WwvvWebView>(find.byType(WwvvWebView))
        .controller;

    Uri page(String name) => Uri.http('localhost:${server.port}', '/$name');

    Future<void> waitFor(String description, bool Function() condition) async {
      final elapsed = Stopwatch()..start();
      while (!condition()) {
        if (elapsed.elapsed > const Duration(seconds: 25)) {
          final state = controller.value;
          fail(
            'Timed out waiting for $description. URL=${state.url}, '
            'title=${state.title}, error=${state.error}, visits=$visits',
          );
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      // Apply any state update to the toolbar before the next tap.
      await tester.pump();
    }

    Future<void> enterAddress(Uri uri) async {
      await tester.enterText(
        find.byKey(const Key('browser-address')),
        uri.toString(),
      );
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
    }

    Future<void> waitForPage(String name) async {
      await waitFor(name, () {
        final state = controller.value;
        return state.url == page(name).toString() &&
            state.title.startsWith('$name ready ') &&
            !state.isLoading &&
            state.error == null;
      });
    }

    await waitFor('native view', () => controller.value.ready);
    await enterAddress(page('first'));
    await waitForPage('first');
    expect(controller.value.canGoBack, isFalse);

    await enterAddress(page('second'));
    await waitForPage('second');
    expect(controller.value.canGoBack, isTrue);

    await tester.tap(find.byKey(const Key('browser-back')));
    await waitForPage('first');
    expect(controller.value.canGoForward, isTrue);

    await tester.tap(find.byKey(const Key('browser-forward')));
    await waitForPage('second');
    final previousVisits = visits['/second']!;
    await tester.tap(find.byKey(const Key('browser-reload')));
    await waitFor('a fresh second page after reload', () {
      final latestVisits = visits['/second']!;
      return latestVisits > previousVisits &&
          controller.value.title == 'second ready $latestVisits' &&
          !controller.value.isLoading;
    });

    await controller.loadHtml(
      '<!doctype html><title>Local document</title><p id="sample">Offline page</p>',
    );
    await waitFor(
      'local HTML',
      () =>
          controller.value.title == 'Local document' &&
          !controller.value.isLoading,
    );
    expect(
      await controller.evaluateJavaScript(
        'document.getElementById("sample").textContent',
      ),
      'Offline page',
    );

    final temporary = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = temporary.port;
    await temporary.close(force: true);
    final retryUri = Uri.http('localhost:$port', '/retry');
    await enterAddress(retryUri);
    await waitFor('connection error', () => controller.value.error != null);
    expect(find.byKey(const Key('browser-retry')), findsOneWidget);

    final recovered = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    addTearDown(() => recovered.close(force: true));
    recovered.listen((request) async {
      request.response.headers.contentType = ContentType.html;
      request.response.write('<!doctype html><title>Recovered</title>');
      await request.response.close();
    });
    await tester.tap(find.byKey(const Key('browser-retry')));
    await waitFor(
      'retry after connection recovery',
      () =>
          controller.value.url == retryUri.toString() &&
          controller.value.title == 'Recovered' &&
          controller.value.error == null,
    );
  });
  controls.main();
  data_tools.main();
  page_api.main();
  windows.main();
}
