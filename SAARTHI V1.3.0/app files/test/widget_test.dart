import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/data/repositories/schedule_repository.dart';
import 'package:saarthi/core/data/stores/commitment_store.dart';
import 'package:saarthi/features/splash/splash_screen.dart';

/// The splash on its own, signed out. The whole app (SaarthiApp) can't be
/// pumped in a test: it starts Firebase and every store.
void main() {
  testWidgets('the splash shows the SAARTHI word wall', (tester) async {
    final store = CommitmentStore(
      ScheduleRepository(ApiClient.withTokenProvider(() async => null)),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(home: SplashScreen(currentUser: () => null)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('SAARTHI'), findsOneWidget);
    expect(find.text('Planning'), findsOneWidget);

    // Leave before the 6 s lap ends and it moves on to the login screen.
    await tester.pumpWidget(const SizedBox());
  });
}
