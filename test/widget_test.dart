import 'package:flutter_test/flutter_test.dart';
import 'package:onegtwogoe/browser.dart';
import 'package:onegtwogoe/wwvv_webview.dart';

void main() {
  test('address bar accepts websites and preserves the full path', () {
    expect(
      webAddress(' example.org/article?q=web#intro '),
      Uri.parse('https://example.org/article?q=web#intro'),
    );
    expect(
      webAddress('http://localhost:8080/demo'),
      Uri.parse('http://localhost:8080/demo'),
    );
    for (final invalid in [
      '',
      'two words',
      'file:///tmp/test',
      'javascript:alert(1)',
    ]) {
      expect(webAddress(invalid), isNull, reason: invalid);
    }
  });

  test(
    'controller rejects invalid URLs and commands before attachment',
    () async {
      final controller = WwvvWebViewController();
      addTearDown(controller.dispose);
      expect(controller.value.ready, isFalse);
      await expectLater(
        controller.load(Uri.parse('file:///example')),
        throwsArgumentError,
      );
      await expectLater(controller.goBack(), throwsStateError);
    },
  );

  test(
    'only HTML directly inside the web asset directory is accepted',
    () async {
      final controller = WwvvWebViewController();
      addTearDown(controller.dispose);
      for (final invalid in [
        '/assets/web/index.html',
        'assets/web/../index.html',
        'assets/web/%2e%2e%2fother.html',
        'assets/web/app.js',
        'file:///tmp/index.html',
      ]) {
        await expectLater(controller.loadAsset(invalid), throwsArgumentError);
      }
      await expectLater(
        controller.loadAsset('assets/web/index.html'),
        throwsStateError,
      );
    },
  );
}
