import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:onegtwogoe/main.dart';
import 'package:onegtwogoe/wwvv_webview.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Bundled diary saves sessions, hypotheses and rules', (
    tester,
  ) async {
    await tester.pumpWidget(const MyApp());
    final controller = tester
        .widget<WwvvWebView>(find.byType(WwvvWebView))
        .controller;
    final js = controller.evaluateJavaScript;

    Future<void> waitFor(String condition) async {
      final elapsed = Stopwatch()..start();
      while (elapsed.elapsed < const Duration(seconds: 20)) {
        final state = controller.value;
        if (state.ready &&
            !state.isLoading &&
            state.url.startsWith('file:///') &&
            state.url.endsWith('/assets/web/index.html') &&
            await js(condition) == true) {
          return;
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      fail(
        'Timed out waiting for $condition. URL=${controller.value.url}, error=${controller.value.error}',
      );
    }

    const ready = "document.documentElement?.dataset.ready === 'true'";
    Future<void> reload() async {
      // Avoid accepting the previous document while WebKit begins navigation.
      await js('delete document.documentElement.dataset.ready');
      await controller.reload();
      await waitFor(ready);
    }

    Future<void> click(String selector) async {
      await js('document.querySelector(${jsonEncode(selector)}).click()');
    }

    Future<void> checkText(String text) => waitFor(
      'document.body.innerText.toLowerCase().includes(${jsonEncode(text.toLowerCase())})',
    );

    Future<void> submit(
      String type,
      Map<String, String> fields, {
      String? action,
    }) async {
      await click('[data-action="${action ?? 'add-$type'}"]');
      await waitFor(
        "!!document.querySelector('#$type-form')?.getClientRects().length",
      );
      if (type != 'rule') {
        expect(
          await js(r'''
          (() => {
            const input = document.querySelector('.date-field input');
            const label = input.previousElementSibling.textContent;
            return /^[A-Z][a-z]{2} \d{1,2}, \d{4}$/.test(label);
          })()
        '''),
          isTrue,
        );
      }
      if (type == 'session') {
        expect(
          await js('''
          (() => {
            const fields = document.getElementById('session-form').elements;
            const date = fields.date.getBoundingClientRect();
            const time = fields.time.getBoundingClientRect();
            return date.right < time.left && time.right <= window.innerWidth;
          })()
        '''),
          isTrue,
        );
      }
      await js('''
        (() => {
          const form = document.querySelector('#$type-form');
          for (const [name, value] of Object.entries(${jsonEncode(fields)})) {
            form.elements.namedItem(name).value = value;
          }
          form.requestSubmit();
        })()
      ''');
      await waitFor(
        "!document.querySelector('#$type-form')?.getClientRects().length",
      );
    }

    await waitFor(ready);
    expect(await js('document.documentElement.lang'), 'en');
    expect(await js('document.title'), '1G Two Game');
    expect(
      await js("document.querySelector('.brand').textContent"),
      '1G Two Game',
    );
    await waitFor(r'/my\s+stats/i.test(document.body.innerText)');
    await waitFor("document.querySelector('.hero img')?.naturalWidth > 0");
    await waitFor('''
      getComputedStyle(document.querySelector('.hero h1')).fontFamily.includes('ApexDisplay') &&
      Array.from(document.fonts).some(font => font.family.includes('ApexDisplay') && font.status === 'loaded')
    ''');

    const key = 'apex.diary.v1';
    final original = await js("localStorage.getItem('$key')") as String?;
    try {
      await js("localStorage.removeItem('$key')");
      await reload();
      await submit('session', {
        'game': 'Rocket League',
        'role': 'Goalkeeper',
        'minutes': '35',
        'result': 'win',
      });
      await waitFor(
        "document.querySelector('.metrics strong').textContent === '1'",
      );
      await reload();
      await click('[data-tab="journal"]');
      await checkText('Rocket League');
      await checkText('Goalkeeper');

      const question = 'Do I win more on a team?';
      const rule = 'Warm up before the first game';
      await click('[data-tab="lab"]');
      await click('[data-action="idea"]');
      await checkText('Do I win more in short sessions?');
      await submit('experiment', {'kind': 'team', 'target': '10', 'game': ''});
      await checkText(question);
      await checkText('1 of 10 sessions logged');
      await click('[data-tab="rules"]');
      await submit('rule', {'text': rule});
      await checkText(rule);
      await reload();
      await click('[data-tab="lab"]');
      await checkText(question);
      await click('[data-tab="rules"]');
      await checkText(rule);

      await click('[data-tab="journal"]');
      await submit('session', {
        'role': 'Striker',
        'minutes': '45',
      }, action: 'edit-session');
      await click('[data-tab="rules"]');
      await click('[data-action="toggle"][aria-pressed="true"]');
      await reload();
      await click('[data-tab="journal"]');
      await waitFor("document.querySelectorAll('.entry').length === 1");
      await checkText('Striker');
      await checkText('45 min');

      await click('[data-tab="rules"]');
      await waitFor(
        "document.querySelector('.toggle')?.getAttribute('aria-pressed') === 'false'",
      );
      await click('[data-action="edit-rule"]');
      await click('[data-action="delete"]');
      await checkText('Delete rule?');
      await click('[data-action="confirm"]');
      await checkText('Build your playbook');

      const derived = 'Play with a team on weekends';
      await click('[data-tab="lab"]');
      await submit('rule', {'text': derived}, action: 'derive');
      await checkText(derived);
      await reload();
      await click('[data-tab="rules"]');
      await waitFor("document.querySelectorAll('.rule').length === 1");
      await checkText(derived);
      await waitFor(
        "document.querySelector('.rule small')?.textContent === '$question'",
      );
    } finally {
      await js(
        original == null
            ? "localStorage.removeItem('$key')"
            : "localStorage.setItem('$key', ${jsonEncode(original)})",
      );
    }
  });
}
