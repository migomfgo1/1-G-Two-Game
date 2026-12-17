import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:onegtwogoe/wwvv_webview.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('page policies, scoped JS replies, user scripts and HTTP events', (
    tester,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final second = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final hits = <String>[];
    void serve(HttpRequest request) {
      final path = request.uri.path;
      hits.add(path);
      request.response.headers.contentType = ContentType.html;
      if (path == '/missing') request.response.statusCode = HttpStatus.notFound;
      request.response.write(
        path == '/frame'
            ? '''<script>
            window.webkit.messageHandlers.wwvvPageBridge.postMessage({name:'echo',args:['frame']})
              .then(()=>parent.postMessage('frame allowed','*'),
                    ()=>parent.postMessage('frame blocked','*'));
          </script>'''
            : '''<!doctype html><title>starting</title>
          <script>
            window.addEventListener('message', e => { window.frameResult = e.data; });
            window.wwvv.callHandler('echo', 7).then(
              reply => { document.title = reply.text + ':' + window.startMarker; },
              error => { window.bridgeError = String(error); document.title = 'denied:' + (window.startMarker || 'none'); });
          </script><body><iframe src="/frame"></iframe></body>''',
      );
      request.response.close();
    }

    server.listen(serve);
    second.listen(serve);
    addTearDown(
      () => Future.wait([server.close(force: true), second.close(force: true)]),
    );
    final origin = Uri.http('localhost:${server.port}');
    final otherOrigin = Uri.http('localhost:${second.port}');
    final controller = WwvvWebViewController();
    final requests = <WwvvNavigationRequest>[];
    final successes = <Uri?>[];
    final errors = <int>[];
    final handlerOrigins = <Uri>[];
    final handlerArgs = <List<Object?>>[];
    controller.onLoadStop = successes.add;
    controller.onHttpError = (url, status, mainFrame) {
      if (mainFrame) errors.add(status);
    };
    await controller.setNavigationHandler((request) {
      requests.add(request);
      return request.url.path != '/blocked';
    });
    await controller.addJavaScriptHandler(
      'echo',
      allowedOrigins: {origin},
      handler: (source, args) {
        handlerOrigins.add(source);
        handlerArgs.add(args);
        return {'text': 'reply'};
      },
    );
    await controller.addUserScript(
      'marker',
      "window.startMarker = 'injected';",
    );
    await controller.addUserScript(
      'end',
      'window.endMarker = document.body.tagName;',
      at: WwvvScriptTime.documentEnd,
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: WwvvWebView(controller: controller),
      ),
    );
    Future<void> waitFor(String label, Future<bool> Function() check) async {
      final start = Stopwatch()..start();
      while (!await check()) {
        if (start.elapsed > const Duration(seconds: 20) ||
            (label == 'JS reply and load stop' &&
                controller.value.title.startsWith('denied:'))) {
          final bridgeError = await controller.evaluateJavaScript(
            'window.bridgeError || null',
          );
          fail(
            'Waiting for $label. URL=${controller.value.url} title=${controller.value.title} error=${controller.value.error} bridge=$bridgeError args=$handlerArgs paths=$hits',
          );
        }
        await tester.pump(const Duration(milliseconds: 75));
      }
    }

    await waitFor('mount', () async => controller.value.ready);
    await controller.load(origin.resolve('/page'));
    await waitFor(
      'JS reply and load stop',
      () async =>
          controller.value.title == 'reply:injected' &&
          successes.contains(origin.resolve('/page')),
    );
    await waitFor(
      'frame denied',
      () async =>
          (await controller.evaluateJavaScript('window.frameResult || null')) ==
          'frame blocked',
    );
    expect(await controller.evaluateJavaScript('window.endMarker'), 'BODY');
    expect(handlerOrigins.map((u) => u.origin), [origin.origin]);
    expect(handlerArgs, [
      [7],
    ]);
    expect(
      requests.any((r) => r.url.path == '/frame' && !r.isMainFrame),
      isTrue,
    );
    await controller.load(origin.resolve('/blocked'));
    await waitFor(
      'policy callback',
      () async => requests.any((r) => r.url.path == '/blocked'),
    );
    await controller.load(otherOrigin.resolve('/missing'));
    await waitFor(
      'HTTP status and foreign origin denial',
      () async =>
          errors.contains(404) && controller.value.title == 'denied:injected',
    );
    expect(hits, isNot(contains('/blocked')));
    expect(handlerOrigins.map((u) => u.origin), [origin.origin]);
    expect(handlerArgs, [
      [7],
    ]);
    await controller.removeJavaScriptHandler('echo');
    await controller.removeUserScript('marker');
    await controller.load(origin.resolve('/removed'));
    await waitFor(
      'removed handler and script',
      () async => controller.value.title == 'denied:none',
    );
    expect(handlerOrigins.map((u) => u.origin), [origin.origin]);
    expect(handlerArgs, [
      [7],
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
