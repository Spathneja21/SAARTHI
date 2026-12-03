import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// A newer Android build on the download site.
@immutable
class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.build,
    required this.pageUrl,
    this.notes = '',
  });

  final String version;
  final int build;

  /// The download page, opened in the browser.
  final Uri pageUrl;
  final String notes;

  /// Reads the site's `/app/version.json` (written by tool/build_site.py).
  /// Null when it isn't usable.
  static AppUpdate? fromJson(Map<String, dynamic> json, Uri site) {
    final build = json['build'];
    final version = json['version'];
    if (build is! int || version is! String) return null;
    final page = json['url'] is String ? json['url'] as String : '/download/';
    return AppUpdate(
      version: version,
      build: build,
      pageUrl: site.resolve(page),
      notes: json['notes'] is String ? json['notes'] as String : '',
    );
  }
}

/// "A new version is out", for the APK handed out from the download page.
///
/// The app isn't in a store, so nothing else tells testers there's an update.
/// Once per launch, Android release builds read `version.json` from the site
/// the build was made for (`--dart-define=AURA_SITE_URL`, set by
/// tool/release_android.sh) and compare its build number with their own. A
/// newer one is offered once per build: "Later" isn't asked again until the
/// next release. Any failure (offline, no site) is silent.
class UpdateCheck {
  UpdateCheck._();

  static const String siteUrl = String.fromEnvironment('AURA_SITE_URL');
  static const _dismissedKey = 'update.dismissedBuild';
  static bool _checked = false;

  /// Whether this build checks at all: Android, with a site to ask.
  static bool get enabled =>
      siteUrl.isNotEmpty &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  /// A newer build than [currentBuild] that hasn't been dismissed, or null.
  @visibleForTesting
  static Future<AppUpdate?> find({
    required Uri site,
    required int currentBuild,
    required http.Client client,
    required SharedPreferences prefs,
  }) async {
    try {
      final res = await client
          .get(site.resolve('/app/version.json'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final json = jsonDecode(res.body);
      if (json is! Map<String, dynamic>) return null;
      final update = AppUpdate.fromJson(json, site);
      if (update == null || update.build <= currentBuild) return null;
      if (prefs.getInt(_dismissedKey) == update.build) return null;
      return update;
    } catch (_) {
      return null;
    }
  }

  /// Checks once per launch and, if there's a newer build, asks.
  static Future<void> maybeOffer(BuildContext context) async {
    if (!enabled || _checked) return;
    _checked = true;
    final info = await PackageInfo.fromPlatform();
    final prefs = await SharedPreferences.getInstance();
    final client = http.Client();
    final update = await find(
      site: Uri.parse(siteUrl),
      currentBuild: int.tryParse(info.buildNumber) ?? 0,
      client: client,
      prefs: prefs,
    );
    client.close();
    if (update == null || !context.mounted) return;
    final get = await showDialog<bool>(
      context: context,
      builder: (context) => UpdateDialog(update: update),
    );
    if (get == true) {
      await launchUrl(update.pageUrl, mode: LaunchMode.externalApplication);
    } else {
      await prefs.setInt(_dismissedKey, update.build);
    }
  }
}

class UpdateDialog extends StatelessWidget {
  const UpdateDialog({super.key, required this.update});

  final AppUpdate update;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Saarthi ${update.version} is out'),
      content: Text(
        [
          if (update.notes.isNotEmpty) update.notes,
          'Download it from the Saarthi page and install it over this one. '
              'Your account and plans stay as they are.',
        ].join('\n\n'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Later'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Download'),
        ),
      ],
    );
  }
}
