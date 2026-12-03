import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saarthi/core/services/update_check.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final site = Uri.parse('https://saarthi.example.org');

  Future<AppUpdate?> find(
    Object? body, {
    int current = 1,
    int status = 200,
    Map<String, Object> stored = const {},
  }) async {
    SharedPreferences.setMockInitialValues(stored);
    final client = MockClient((req) async {
      expect(
        req.url.toString(),
        'https://saarthi.example.org/app/version.json',
      );
      return http.Response(body is String ? body : jsonEncode(body), status);
    });
    return UpdateCheck.find(
      site: site,
      currentBuild: current,
      client: client,
      prefs: await SharedPreferences.getInstance(),
    );
  }

  const newer = {
    'version': '1.0.1',
    'build': 2,
    'url': '/download/',
    'notes': 'Fixes',
  };

  test('a newer build is offered, with the page on the same site', () async {
    final u = await find(newer);
    expect(u?.version, '1.0.1');
    expect(u?.pageUrl.toString(), 'https://saarthi.example.org/download/');
    expect(u?.notes, 'Fixes');
  });

  test('the same or an older build is not', () async {
    expect(await find(newer, current: 2), isNull);
    expect(await find(newer, current: 3), isNull);
  });

  test('a build the user said "Later" to is not offered again', () async {
    expect(await find(newer, stored: {'update.dismissedBuild': 2}), isNull);
    expect(await find(newer, stored: {'update.dismissedBuild': 1}), isNotNull);
  });

  test('a missing or broken file is silent', () async {
    expect(await find('nope', status: 404), isNull);
    expect(await find('{not json'), isNull);
    expect(await find({'version': '1.0.1'}), isNull);
  });
}
