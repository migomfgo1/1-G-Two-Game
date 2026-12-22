import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Each response describes either the diary or the WebView, never both.
sealed class AppConfig {
  const AppConfig();

  factory AppConfig.fromJson(Object? json) {
    if (json case {'lab': _, 'rules': _}) {
      return DiaryConfig.fromJson(json);
    }
    return WebViewConfig.fromJson(json);
  }
}

final class WebViewConfig extends AppConfig {
  const WebViewConfig._({
    required this.userAgent,
    required this.safeArea,
    required this.lightBackground,
    required this.darkBackground,
    required this.backButtonHosts,
  });

  final String? userAgent;
  final bool safeArea;
  final int? lightBackground;
  final int? darkBackground;
  final Set<String> backButtonHosts;

  factory WebViewConfig.fromJson(Object? json) {
    if (json case {
      'fullua': String agent,
      'safearea': bool safeArea,
      'adata': Map<String, Object?> appearance,
    }) {
      final fallback = switch (json) {
        {'content': {'safearea_color': final color}} => _color(color),
        _ => null,
      };
      final validAgent =
          agent.trim().isNotEmpty &&
          agent.length <= 1024 &&
          !RegExp(r'[^\x20-\x7e]').hasMatch(agent);
      return WebViewConfig._(
        userAgent: validAgent ? agent.trim() : null,
        safeArea: safeArea,
        lightBackground: _color(appearance['bgsareaw']) ?? fallback,
        darkBackground: _color(appearance['bgsareab']) ?? fallback,
        backButtonHosts: _backHosts(appearance['buttonswl']),
      );
    }
    throw const FormatException('Unknown configuration format');
  }

  static int? _color(Object? value) {
    if (value is! String || !RegExp(r'^#[a-fA-F0-9]{6}$').hasMatch(value)) {
      return null;
    }
    return 0xff000000 | int.parse(value.substring(1), radix: 16);
  }

  static Set<String> _backHosts(Object? entries) {
    if (entries is! List<Object?>) return const {};
    final hosts = <String>{};
    for (final entry in entries.whereType<String>()) {
      final value = entry.trim();
      final url = Uri.tryParse(
        value.contains('://') ? value : 'https://$value',
      );
      if (url != null &&
          url.scheme == 'https' &&
          url.userInfo.isEmpty &&
          url.host.isNotEmpty &&
          !url.hasPort &&
          !url.host.contains('*')) {
        hosts.add(url.host);
      }
    }
    return Set.unmodifiable(hosts);
  }

  bool showBackFor(String address) {
    if (backButtonHosts.isEmpty) return false;
    final url = Uri.tryParse(address);
    return url != null &&
        url.scheme == 'https' &&
        url.userInfo.isEmpty &&
        backButtonHosts.contains(url.host);
  }
}

/// Only these settings cross the bridge. The response is never used as code.
final class DiaryConfig extends AppConfig {
  const DiaryConfig._({
    required this.version,
    required this.defaultKind,
    required this.defaultTarget,
    required this.targetOptions,
    required this.questions,
    required this.suggestions,
  });

  final int version;
  final String defaultKind;
  final int defaultTarget;
  final List<int> targetOptions;
  final Map<String, String> questions;
  final List<String> suggestions;

  static const _kinds = ['time', 'length', 'team', 'warmup'];

  static String _label(Object? value) {
    if (value is! String || value.trim().isEmpty || value.length > 500) {
      throw const FormatException('Invalid diary text');
    }
    return value.trim();
  }

  factory DiaryConfig.fromJson(Object? json) {
    if (json case {
      'version': int version,
      'lab': {
        'defaultKind': String kind,
        'defaultTarget': int target,
        'targetOptions': List<Object?> options,
        'questions': Map<String, Object?> questions,
      },
      'rules': {'suggestions': List<Object?> suggestions},
    }) {
      if (version < 1 || !_kinds.contains(kind)) {
        throw const FormatException('Invalid diary version or question type');
      }

      // Each comparison needs two equally sized groups of scored sessions.
      final targets = <int>{};
      for (final option in options) {
        if (option is! int || option <= 0 || option.isOdd) {
          throw const FormatException('Invalid session target');
        }
        targets.add(option);
      }
      if (!targets.contains(target)) {
        throw const FormatException('Default target missing from options');
      }
      return DiaryConfig._(
        version: version,
        defaultKind: kind,
        defaultTarget: target,
        targetOptions: targets.toList()..sort(),
        questions: {for (final key in _kinds) key: _label(questions[key])},
        suggestions: suggestions.map(_label).toSet().toList(),
      );
    }
    throw const FormatException('Unexpected diary configuration');
  }

  Map<String, Object> toJson() => {
    'version': version,
    'lab': {
      'defaultKind': defaultKind,
      'defaultTarget': defaultTarget,
      'targetOptions': targetOptions,
      'questions': questions,
    },
    'rules': {'suggestions': suggestions},
  };
}

final _configUrl = Uri.parse('https://1gtwogame.cloud/config/test-ios1-o03s');

Future<AppConfig> fetchAppConfig({
  Uri? endpoint,
  Duration timeout = const Duration(seconds: 6),
}) async {
  final client = HttpClient();
  try {
    return await _readConfig(client, endpoint ?? _configUrl).timeout(timeout);
  } finally {
    client.close(force: true);
  }
}

Future<AppConfig> _readConfig(HttpClient client, Uri url) async {
  const maxBytes = 64 * 1024;
  final request = await client.getUrl(url);
  request.followRedirects = false;
  request.headers.set(HttpHeaders.acceptHeader, 'application/json');
  final response = await request.close();
  if (response.statusCode != HttpStatus.ok) {
    throw HttpException('Config HTTP ${response.statusCode}');
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (bytes.length + chunk.length > maxBytes) {
      throw const FormatException('Configuration too large');
    }
    bytes.add(chunk);
  }
  return AppConfig.fromJson(jsonDecode(utf8.decode(bytes.takeBytes())));
}
