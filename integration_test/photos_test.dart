import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:onegtwogoe/main.dart';
import 'package:onegtwogoe/wwvv_webview.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Session and hypothesis photos survive reload and edits', (
    tester,
  ) async {
    await tester.pumpWidget(const MyApp());
    final controller = tester
        .widget<WwvvWebView>(find.byType(WwvvWebView))
        .controller;
    final js = controller.evaluateJavaScript;
    const key = 'apex.diary.v1';
    const ready = "document.documentElement?.dataset.ready === 'true'";

    Future<void> waitFor(String condition) async {
      final timer = Stopwatch()..start();
      while (timer.elapsed < const Duration(seconds: 15)) {
        if (controller.value.ready &&
            !controller.value.isLoading &&
            await js(condition) == true) {
          return;
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      final error = await js(
        "document.querySelector('#sheet [role=alert]')?.innerText",
      );
      fail(
        'Timed out waiting for $condition. ${controller.value.error} $error',
      );
    }

    Future<void> reload() async {
      await js('delete document.documentElement.dataset.ready');
      await controller.reload();
      await waitFor(ready);
    }

    Future<void> click(String selector) async {
      await js('document.querySelector(${jsonEncode(selector)}).click()');
    }

    Future<void> thumbnails(int count) => waitFor('''
      (() => {
        const images = [...document.querySelectorAll('.photo-editor .photo-thumb img')];
        return images.length === $count && images.every(img => img.naturalWidth > 0) &&
          document.querySelector('form button[type=submit]')?.disabled === false;
      })()
    ''');

    Future<void> save() async {
      await click('form button[type=submit]');
      await waitFor("!document.querySelector('#sheet form')");
    }

    Future<List<String>> photoIds(String list) async {
      final ids = await js(
        "JSON.parse(localStorage.getItem('$key')).$list[0].photos",
      );
      return (ids as List).cast<String>();
    }

    final created = <String>{};
    Future<void> attach(String type, int count) async {
      await click('[data-action=add-$type]');
      // Exercise the file input's real change handler without opening Photos.
      await js('''
        (() => {
          const form = document.getElementById('$type-form');
          if (form.elements.minutes) {
            form.elements.game.value = 'Rocket League';
            form.elements.minutes.value = '25';
          }
          const picker = form.querySelector('input[type=file][multiple][accept*="image/"]');
          const files = new DataTransfer();
          for (let i = 0; i < $count; i++) {
            const canvas = document.createElement('canvas');
            canvas.width = i ? 160 : 320;
            canvas.height = i ? 320 : 160;
            const ctx = canvas.getContext('2d');
            ctx.fillStyle = i ? 'red' : 'blue';
            ctx.fillRect(0, 0, canvas.width, canvas.height);
            const png = atob(canvas.toDataURL().split(',')[1]);
            const bytes = Uint8Array.from(png, c => c.charCodeAt(0));
            files.items.add(new File([bytes], i + '.png', { type: 'image/png' }));
          }
          picker.files = files.files;
          picker.dispatchEvent(new Event('change', { bubbles: true }));
        })()
      ''');
      await thumbnails(count);
      await save();
      final ids = await photoIds('${type}s');
      created.addAll(ids);
      expect(ids, hasLength(count));
    }

    // Only inspect or remove keys that this test created.
    Future<bool> cleared({bool cleanup = false}) async {
      final result = await controller.callAsyncJavaScript(
        '''
        return new Promise((resolve, reject) => {
          const request = indexedDB.open('apex.diary.photos');
          request.onerror = () => reject(request.error);
          request.onsuccess = () => {
            const db = request.result;
            const tx = db.transaction('images', cleanup ? 'readwrite' : 'readonly');
            const store = tx.objectStore('images');
            let empty = true;
            for (const id of ids) {
              for (const key of [id, id + '.thumb']) {
                if (cleanup) store.delete(key);
                else store.count(key).onsuccess = e => { if (e.target.result) empty = false; };
              }
            }
            tx.oncomplete = () => resolve(empty);
            tx.onabort = () => reject(tx.error);
            db.close();
          };
        });
      ''',
        arguments: {'ids': created.toList(), 'cleanup': cleanup},
      );
      return result == true;
    }

    Future<void> delete(String type) async {
      await click('[data-action=edit-$type]');
      await click('[data-action=delete]');
      await click('[data-action=confirm]');
      await waitFor("!document.querySelector('[data-action=edit-$type]')");
    }

    await waitFor(ready);
    final original = await js("localStorage.getItem('$key')") as String?;
    try {
      await js("localStorage.removeItem('$key')");
      await reload();
      await attach('session', 2);
      final session = await photoIds('sessions');
      await click('[data-tab=lab]');
      await attach('experiment', 1);
      expect(created, hasLength(3));
      await reload();
      await click('[data-tab=journal]');
      await waitFor(
        "document.querySelector('.entry .photo-thumb img')?.naturalWidth > 0",
      );
      await click('.entry .photo-thumb');
      const image = "document.querySelector('#photo-viewer img')";
      const counter =
          "document.querySelector('.photo-counter')?.textContent.trim()";
      await waitFor("$counter === '1 / 2' && $image?.naturalWidth > 0");
      await click('.photo-next');
      await waitFor(
        "$counter === '2 / 2' && $image?.naturalHeight > $image?.naturalWidth",
      );
      await click('.photo-close');
      await click('[data-action=edit-session]');
      await thumbnails(2);
      await click('.photo-remove');
      await thumbnails(1);
      await click('#sheet [data-action=close]');
      expect(await photoIds('sessions'), session);
      await click('[data-action=edit-session]');
      await thumbnails(2);
      await click('.photo-remove');
      await thumbnails(1);
      await save();
      expect(await photoIds('sessions'), [session.last]);
      await delete('session');
      await click('[data-tab=lab]');
      await waitFor(
        "document.querySelector('.comparison .photo-thumb img')?.naturalWidth > 0",
      );
      await delete('experiment');
      for (var i = 0; i < 30 && !await cleared(); i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(await cleared(), isTrue);
    } finally {
      await js(
        original == null
            ? "localStorage.removeItem('$key')"
            : "localStorage.setItem('$key', ${jsonEncode(original)})",
      );
      if (created.isNotEmpty) await cleared(cleanup: true);
    }
  });
}
