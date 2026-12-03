import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'core/services/deep_links.dart';
import 'core/services/telemetry.dart';
import 'firebase_options.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The bundled display face's licence (SIL OFL), shown in the app's
  // licences page with the packages'.
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Bricolage Grotesque',
    ], await rootBundle.loadString('assets/fonts/BricolageGrotesque-OFL.txt'));
    yield LicenseEntryWithLineBreaks([
      'Geist',
    ], await rootBundle.loadString('assets/fonts/Geist-OFL.txt'));
  });
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await Telemetry.init();
  FirebaseAuth.instance.authStateChanges().listen(
    (user) => Telemetry.setUser(user?.uid),
  );
  runApp(const SaarthiApp());
  // Links from the password-reset page (saarthi://…) open their screen.
  DeepLinkHandler(appNavigatorKey).start();
}
