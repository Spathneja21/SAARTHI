import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'core/api/api_client.dart';
import 'core/calendar/calendar_source.dart';
import 'core/calendar/calendar_sync_store.dart';
import 'core/data/repositories/analytics_repository.dart';
import 'core/data/repositories/schedule_repository.dart';
import 'core/data/repositories/task_repository.dart';
import 'core/data/repositories/voice_repository.dart';
import 'core/data/stores/behavior_profile_store.dart';
import 'core/data/stores/commitment_store.dart';
import 'core/data/stores/schedule_slot_store.dart';
import 'core/data/stores/task_store.dart';
import 'core/notifications/notification_prefs.dart';
import 'core/notifications/notification_service.dart';
import 'core/notifications/notification_sync.dart';
import 'core/data/repositories/notification_repository.dart';
import 'core/data/stores/notification_inbox_store.dart';
import 'features/assistant/assistant_chat.dart';
import 'features/avatar/saarthi_avatar.dart';
import 'core/services/speech_service.dart';
import 'features/splash/splash_screen.dart';
import 'shared/theme/palette.dart';
import 'shared/theme/typography.dart';
import 'shared/theme/shapes.dart';

/// Light or dark. Dark is the default (Shabd, 4 Dec); `main` loads the
/// saved choice before the first frame (see `ThemePrefs`).
final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.dark);

/// The app's navigator, for opening screens from outside the widget tree
/// (links into the app).
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

class SaarthiApp extends StatelessWidget {
  const SaarthiApp({super.key});

  @override
  Widget build(BuildContext context) {
    // --- SHAPE ---
    const cardRadius = 18.0;
    const controlRadius = 14.0;
    const buttonRadius = 14.0;

    // --- COLOR PALETTE ---
    // Navy Pier with Enzo's orange; values and contrast in
    // shared/theme/palette.dart.
    //
    // Light: navy on mist. Dark: sky on night, where sky is too light for
    // white text, so buttons and selected chips carry night-coloured text.
    const primaryLight = Palette.navy;
    const primaryDark = Palette.sky;
    const onPrimaryDark = Palette.night;

    const bgLight = Palette.mist;
    const bgDark = Palette.night;

    const surfaceLight = Color(0xFFFFFFFF);
    const surfaceDark = Palette.nightSurface;

    const textLight = Palette.ink;
    const textDark = Palette.mist;
    const textMutedLight = Palette.inkMuted;
    const textMutedDark = Palette.mistMuted;

    // --- TYPOGRAPHY ---
    // The text face is decided in shared/theme/typography.dart.
    final baseTextThemeLight = AppType.textTheme(ThemeData.light().textTheme);
    final baseTextThemeDark = AppType.textTheme(ThemeData.dark().textTheme);

    final customTextThemeLight = baseTextThemeLight.copyWith(
      displaySmall: baseTextThemeLight.displaySmall?.copyWith(color: textLight),
      headlineMedium: baseTextThemeLight.headlineMedium?.copyWith(
        color: textLight,
      ),
      titleLarge: baseTextThemeLight.titleLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: textLight,
      ),
      titleMedium: baseTextThemeLight.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: textLight,
      ),
      bodyLarge: baseTextThemeLight.bodyLarge?.copyWith(color: textLight),
      bodyMedium: baseTextThemeLight.bodyMedium?.copyWith(color: textLight),
      labelSmall: baseTextThemeLight.labelSmall?.copyWith(
        fontWeight: FontWeight.w500,
        color: textMutedLight,
      ),
    );

    final customTextThemeDark = baseTextThemeDark.copyWith(
      displaySmall: baseTextThemeDark.displaySmall?.copyWith(color: textDark),
      headlineMedium: baseTextThemeDark.headlineMedium?.copyWith(
        color: textDark,
      ),
      titleLarge: baseTextThemeDark.titleLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: textDark,
      ),
      titleMedium: baseTextThemeDark.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: textDark,
      ),
      bodyLarge: baseTextThemeDark.bodyLarge?.copyWith(color: textDark),
      bodyMedium: baseTextThemeDark.bodyMedium?.copyWith(color: textDark),
      labelSmall: baseTextThemeDark.labelSmall?.copyWith(
        fontWeight: FontWeight.w500,
        color: textMutedDark,
      ),
    );

    // The time picker reads colour roles our schemes leave unset (tertiary
    // and surface containers, outline), so it fell back to an orange AM, a
    // stark white outline and an hour box the colour of the dialog. Here the
    // selected AM/PM matches the selected hour/minute, and AM/PM is one
    // control: Flutter only splits it into joined halves for a
    // RoundedRectangleBorder, so it doesn't get the squircle.
    TimePickerThemeData timePicker(Color primary, Color onPrimary, Color text) {
      Color selectedOr(Color other) => WidgetStateColor.resolveWith(
        (states) => states.contains(WidgetState.selected) ? primary : other,
      );
      Color textOn(Color other) => WidgetStateColor.resolveWith(
        (states) => states.contains(WidgetState.selected) ? onPrimary : other,
      );
      return TimePickerThemeData(
        shape: AppShapes.squircle(cardRadius),
        hourMinuteShape: AppShapes.squircle(controlRadius),
        hourMinuteColor: selectedOr(text.withValues(alpha: 0.08)),
        hourMinuteTextColor: textOn(text),
        dayPeriodShape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(controlRadius)),
        ),
        dayPeriodBorderSide: BorderSide(color: text.withValues(alpha: 0.16)),
        dayPeriodColor: selectedOr(Colors.transparent),
        dayPeriodTextColor: textOn(text.withValues(alpha: 0.7)),
      );
    }

    // --- LIGHT THEME ---
    final lightTheme = ThemeData(
      brightness: Brightness.light,
      scaffoldBackgroundColor: bgLight,
      dividerColor: textLight.withValues(alpha: 0.10),
      colorScheme: const ColorScheme.light(
        primary: primaryLight,
        secondary: Palette.sky,
        tertiary: Palette.enzo,
        surface: surfaceLight,
        error: Palette.errorLight,
        onPrimary: Colors.white,
        onSecondary: Palette.night,
        onTertiary: Palette.night,
        onSurface: textLight,
      ),
      textTheme: customTextThemeLight,
      appBarTheme: AppBarTheme(
        backgroundColor: bgLight,
        // Dark status-bar icons: the background's top-left corner is white.
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: primaryLight),
        titleTextStyle: AppType.greeting(textLight),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceLight,
        border: AppShapes.inputBorder(14, side: BorderSide.none),
        enabledBorder: AppShapes.inputBorder(
          14,
          side: BorderSide(color: textLight.withValues(alpha: 0.09)),
        ),
        focusedBorder: AppShapes.inputBorder(
          14,
          side: const BorderSide(color: primaryLight, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        hintStyle: TextStyle(fontFamily: AppType.text, color: textMutedLight),
      ),
      cardTheme: CardThemeData(
        color: surfaceLight,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: AppShapes.squircle(cardRadius),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceLight,
        surfaceTintColor: Colors.transparent,
        shape: AppShapes.squircle(cardRadius),
        titleTextStyle: customTextThemeLight.titleLarge,
      ),
      // The pickers are dialogs too; without these they keep circular-arc
      // corners while every other surface is a squircle. Day cells stay
      // circles, as on iOS.
      datePickerTheme: DatePickerThemeData(
        shape: AppShapes.squircle(cardRadius),
      ),
      timePickerTheme: timePicker(primaryLight, Colors.white, textLight),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryLight,
          foregroundColor: Colors.white,
          disabledBackgroundColor: textMutedLight.withValues(alpha: 0.25),
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: AppShapes.squircle(buttonRadius),
          textStyle: TextStyle(
            fontFamily: AppType.text,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primaryLight,
          textStyle: TextStyle(
            fontFamily: AppType.text,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: primaryLight),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: primaryLight,
        inactiveTrackColor: primaryLight.withValues(alpha: 0.15),
        thumbColor: primaryLight,
        overlayColor: primaryLight.withValues(alpha: 0.12),
        valueIndicatorColor: primaryLight,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: bgLight,
        selectedColor: primaryLight,
        disabledColor: textMutedLight.withValues(alpha: 0.15),
        labelStyle: TextStyle(
          fontFamily: AppType.text,
          fontWeight: FontWeight.w600,
          color: textLight,
        ),
        secondaryLabelStyle: TextStyle(
          fontFamily: AppType.text,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
        side: BorderSide(color: textLight.withValues(alpha: 0.10)),
        shape: AppShapes.squircle(controlRadius),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: primaryLight,
        shape: AppShapes.squircle(controlRadius),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: textLight,
        contentTextStyle: TextStyle(
          fontFamily: AppType.text,
          color: Colors.white,
        ),
        behavior: SnackBarBehavior.floating,
        shape: AppShapes.squircle(controlRadius),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surfaceLight,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: AppShapes.squircle(controlRadius),
      ),
      dividerTheme: DividerThemeData(
        color: textLight.withValues(alpha: 0.10),
        thickness: 1,
        space: 1,
      ),
    );

    // --- DARK THEME ---
    final darkTheme = ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bgDark,
      dividerColor: Colors.white.withValues(alpha: 0.08),
      colorScheme: const ColorScheme.dark(
        primary: primaryDark,
        secondary: Palette.navy,
        tertiary: Palette.enzo,
        surface: surfaceDark,
        error: Palette.errorDark,
        onPrimary: onPrimaryDark,
        onSecondary: Colors.white,
        onTertiary: Palette.night,
        onError: Palette.night,
        onSurface: textDark,
      ),
      textTheme: customTextThemeDark,
      appBarTheme: AppBarTheme(
        backgroundColor: bgDark,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: primaryDark),
        titleTextStyle: AppType.greeting(textDark),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceDark,
        border: AppShapes.inputBorder(14, side: BorderSide.none),
        enabledBorder: AppShapes.inputBorder(
          14,
          side: BorderSide(color: Colors.white.withValues(alpha: 0.05)),
        ),
        focusedBorder: AppShapes.inputBorder(
          14,
          side: const BorderSide(color: primaryDark, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        hintStyle: TextStyle(fontFamily: AppType.text, color: textMutedDark),
      ),
      cardTheme: CardThemeData(
        color: surfaceDark,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: AppShapes.squircle(cardRadius),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceDark,
        surfaceTintColor: Colors.transparent,
        shape: AppShapes.squircle(cardRadius),
        titleTextStyle: customTextThemeDark.titleLarge,
      ),
      // The pickers are dialogs too; without these they keep circular-arc
      // corners while every other surface is a squircle. Day cells stay
      // circles, as on iOS.
      datePickerTheme: DatePickerThemeData(
        shape: AppShapes.squircle(cardRadius),
      ),
      timePickerTheme: timePicker(primaryDark, onPrimaryDark, textDark),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryDark,
          foregroundColor: onPrimaryDark,
          disabledBackgroundColor: textMutedDark.withValues(alpha: 0.25),
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: AppShapes.squircle(buttonRadius),
          textStyle: TextStyle(
            fontFamily: AppType.text,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primaryDark,
          textStyle: TextStyle(
            fontFamily: AppType.text,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: primaryDark),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: primaryDark,
        inactiveTrackColor: primaryDark.withValues(alpha: 0.2),
        thumbColor: primaryDark,
        overlayColor: primaryDark.withValues(alpha: 0.12),
        valueIndicatorColor: primaryDark,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surfaceDark,
        selectedColor: primaryDark,
        disabledColor: textMutedDark.withValues(alpha: 0.15),
        labelStyle: TextStyle(
          fontFamily: AppType.text,
          fontWeight: FontWeight.w600,
          color: textDark,
        ),
        secondaryLabelStyle: TextStyle(
          fontFamily: AppType.text,
          fontWeight: FontWeight.w600,
          color: onPrimaryDark,
        ),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        shape: AppShapes.squircle(controlRadius),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: primaryDark,
        shape: AppShapes.squircle(controlRadius),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceDark,
        contentTextStyle: TextStyle(fontFamily: AppType.text, color: textDark),
        behavior: SnackBarBehavior.floating,
        shape: AppShapes.squircle(controlRadius),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surfaceDark,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: AppShapes.squircle(controlRadius),
      ),
      dividerTheme: DividerThemeData(
        color: Colors.white.withValues(alpha: 0.08),
        thickness: 1,
        space: 1,
      ),
    );

    // One ApiClient and one instance of each store for the whole app.
    //
    // Previously OnboardingFlow and HomeScreen each constructed their own
    // ScheduleStore and only agreed because both read the same
    // SharedPreferences key. With server state that breaks down: two copies
    // would drift the moment either one wrote. Hoisting them here also means a
    // screen no longer disposes state that another screen still needs.
    return MultiProvider(
      providers: [
        Provider<ApiClient>(
          create: (_) => ApiClient(),
          dispose: (_, client) => client.dispose(),
        ),
        Provider<TaskRepository>(
          create: (ctx) => TaskRepository(ctx.read<ApiClient>()),
        ),
        Provider<ScheduleRepository>(
          create: (ctx) => ScheduleRepository(ctx.read<ApiClient>()),
        ),
        Provider<AnalyticsRepository>(
          create: (ctx) => AnalyticsRepository(ctx.read<ApiClient>()),
        ),
        Provider<VoiceRepository>(
          create: (ctx) => VoiceRepository(ctx.read<ApiClient>()),
        ),
        // Typed as the interface so tests can provide a scripted fake.
        Provider<SpeechService>(
          create: (_) => DeviceSpeechService(),
          dispose: (_, speech) => speech.dispose(),
        ),
        ChangeNotifierProvider<TaskStore>(
          create: (ctx) => TaskStore(ctx.read<TaskRepository>()),
        ),
        ChangeNotifierProvider<ScheduleSlotStore>(
          create: (ctx) => ScheduleSlotStore(
            ctx.read<ScheduleRepository>(),
            // Finished or dropped tasks lose their sessions on purpose; only
            // an open task without one has been squeezed out.
            isTaskOpen: (id) =>
                ctx.read<TaskStore>().byId(id)?.status.isResolved == false,
          ),
        ),
        ChangeNotifierProvider<CommitmentStore>(
          // A new commitment makes the server move planner sessions off it,
          // so reload them and let Home's banner say what moved.
          create: (ctx) => CommitmentStore(
            ctx.read<ScheduleRepository>(),
            onChanged: () async {
              final slots = ctx.read<ScheduleSlotStore>();
              await Future.wait([
                ctx.read<TaskStore>().load(),
                slots.refresh(),
              ]);
              await slots.checkForChanges(refreshDays: false);
            },
          ),
        ),
        // Copies the phone calendar's busy times into commitments so the
        // planner works around them. Not lazy: it starts syncing on sign-in
        // without anything asking for it.
        ChangeNotifierProvider<CalendarSyncStore>(
          lazy: false,
          create: (ctx) => CalendarSyncStore(
            source: DeviceCalendarSource(),
            commitments: ctx.read<CommitmentStore>(),
            currentUid: () => FirebaseAuth.instance.currentUser?.uid,
          )..start(),
        ),
        ChangeNotifierProvider<BehaviorProfileStore>(
          create: (ctx) =>
              BehaviorProfileStore(ctx.read<AnalyticsRepository>()),
        ),
        Provider<NotificationRepository>(
          create: (ctx) => NotificationRepository(ctx.read<ApiClient>()),
        ),
        ChangeNotifierProvider<NotificationInboxStore>(
          create: (ctx) =>
              NotificationInboxStore(ctx.read<NotificationRepository>()),
        ),
        // The conversation with Saarthi, kept for the session. A confirmed
        // command reloads tasks and the timeline, then looks for what moved:
        // "plan my tasks" re-places everything unpinned, and Home's banner
        // then says what changed.
        ChangeNotifierProvider<AssistantChat>(
          create: (ctx) => AssistantChat(
            ctx.read<VoiceRepository>(),
            onApplied: () async {
              final slots = ctx.read<ScheduleSlotStore>();
              await Future.wait([
                ctx.read<TaskStore>().load(),
                slots.refresh(),
              ]);
              await slots.checkForChanges(refreshDays: false);
            },
          ),
        ),
        // Saarthi's face on Home: anything can make it react (a finished task
        // celebrates, a plan that doesn't fit worries it).
        ChangeNotifierProvider<AvatarController>(
          create: (_) => AvatarController(),
        ),
        ChangeNotifierProvider<NotificationPrefsStore>(
          create: (_) => NotificationPrefsStore()..load(),
        ),
        // Typed as the interface so tests can provide a fake.
        Provider<NotificationService>(
          create: (_) => LocalNotificationService()..init(),
        ),
        // Not lazy: nothing reads it — it only listens to the stores above and
        // keeps the device's reminders matching them — so it has to be created
        // up front rather than on first use.
        Provider<NotificationSync>(
          lazy: false,
          create: (ctx) => NotificationSync(
            service: ctx.read<NotificationService>(),
            schedule: ctx.read<ScheduleRepository>(),
            tasks: ctx.read<TaskStore>(),
            slots: ctx.read<ScheduleSlotStore>(),
            prefs: ctx.read<NotificationPrefsStore>(),
            notifications: ctx.read<NotificationRepository>(),
            inbox: ctx.read<NotificationInboxStore>(),
            isSignedIn: () => FirebaseAuth.instance.currentUser != null,
          )..start(),
          dispose: (_, sync) => sync.dispose(),
        ),
      ],
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: themeNotifier,
        builder: (context, ThemeMode currentMode, child) {
          return MaterialApp(
            navigatorKey: appNavigatorKey,
            title: 'Saarthi',
            debugShowCheckedModeBanner: false,
            themeMode: currentMode,
            theme: lightTheme,
            darkTheme: darkTheme,
            home: const SplashScreen(),
          );
        },
      ),
    );
  }
}
