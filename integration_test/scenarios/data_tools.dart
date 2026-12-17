import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:onegtwogoe/wwvv_webview.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'WebKit filters and sends cookies, finds text and exports the page',
    (tester) async {
      final controller = WwvvWebViewController(
        settings: const WwvvWebViewSettings(incognito: true),
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      String? sentCookie;
      server.listen((request) async {
        if (request.uri.path == '/article/view') {
          sentCookie = request.headers.value(HttpHeaders.cookieHeader);
        }
        request.response.headers.contentType = ContentType.html;
        request.response.write(
          '<!doctype html><title>Article</title><p>River delta</p>',
        );
        await request.response.close();
      });
      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: WwvvWebView(controller: controller),
          ),
        );
        Future<void> waitFor(String label, bool Function() predicate) async {
          final watch = Stopwatch()..start();
          while (!predicate()) {
            if (watch.elapsed > const Duration(seconds: 20)) {
              fail('Timed out waiting for $label: ${controller.value.error}');
            }
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        await waitFor('native view', () => controller.value.ready);
        final page = Uri.http('localhost:${server.port}', '/article/view');
        await controller.setCookie(
          page,
          name: 'reader',
          value: 'sample',
          path: '/article',
          httpOnly: true,
          sameSite: WwvvSameSite.lax,
        );
        final reader = (await controller.getCookies(page))
            .singleWhere((cookie) => cookie.name == 'reader');
        expect(reader.httpOnly, isTrue);
        expect(reader.hostOnly, isTrue);
        expect(reader.sameSite, WwvvSameSite.lax);
        expect(
          await controller.getCookies(page.replace(path: '/articles')),
          isEmpty,
        );
        expect(
          await controller.getCookies(page.replace(host: 'sub.localhost')),
          isEmpty,
        );
        final origin = Uri.parse('https://www.example.org');
        await controller.setCookie(
          origin,
          name: 'scope',
          value: 'shared',
          domain: 'example.org',
          secure: true,
        );
        expect(
          (await controller.getCookies(Uri.parse('https://news.example.org')))
              .single
              .hostOnly,
          isFalse,
        );
        expect(
          await controller.getCookies(Uri.parse('http://news.example.org')),
          isEmpty,
        );

        await controller.load(page);
        await waitFor(
          'local article',
          () =>
              controller.value.title == 'Article' &&
              !controller.value.isLoading,
        );
        expect(sentCookie, contains('reader=sample'));
        expect(
          await controller.evaluateJavaScript('document.cookie'),
          isNot(contains('reader=')),
        );
        expect(await controller.findText('River delta'), isTrue);
        expect(await controller.findText('Not present'), isFalse);
        expect((await controller.takeScreenshot()).take(8).toList(), [
          137,
          80,
          78,
          71,
          13,
          10,
          26,
          10,
        ]);
        expect(
          String.fromCharCodes((await controller.createPdf()).take(5)),
          '%PDF-',
        );

        await controller.clearCache();
        expect((await controller.getCookies(page)).single.name, 'reader');
        await controller.deleteCookie(page, name: 'reader', path: '/article');
        expect(await controller.getCookies(page), isEmpty);
        expect((await controller.getAllCookies()).single.name, 'scope');
        await controller.deleteAllCookies();
        expect(await controller.getAllCookies(), isEmpty);
        await controller.setCookie(page, name: 'again', value: '1');
        await controller.clearWebsiteData();
        expect(await controller.getAllCookies(), isEmpty);

        await controller.setCookie(page, name: 'previousSession', value: '1');
        final next = WwvvWebViewController(
          settings: const WwvvWebViewSettings(incognito: true),
        );
        try {
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: WwvvWebView(controller: next),
            ),
          );
          await waitFor('new private session', () => next.value.ready);
          expect(controller.value.ready, isFalse);
          expect(await next.getAllCookies(), isEmpty);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          next.dispose();
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      }
    },
  );
}
