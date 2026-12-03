import 'package:device_calendar_plus/device_calendar_plus.dart' as dc;

/// Whether Saarthi may read the phone's calendars.
enum CalendarAccess {
  granted,

  /// Never asked; asking shows the system prompt.
  notAsked,

  /// Refused (or limited to adding events, or blocked by a parent or an
  /// employer): only the system Settings app can change it now.
  denied,
}

/// One of the phone's calendars, such as a Google account's main calendar,
/// a shared work calendar or "Holidays in India".
class DeviceCalendarInfo {
  const DeviceCalendarInfo({
    required this.id,
    required this.name,
    this.account,
    this.colorValue,
    this.isPrimary = false,
    this.readOnly = false,
    this.hidden = false,
  });

  final String id;
  final String name;

  /// The account it syncs from, usually an email address. Null for calendars
  /// kept only on the phone.
  final String? account;

  /// ARGB, as `Color.value` would give.
  final int? colorValue;
  final bool isPrimary;
  final bool readOnly;
  final bool hidden;
}

/// One event (or one occurrence of a repeating event) read from the phone.
class DeviceEvent {
  const DeviceEvent({
    required this.title,
    required this.start,
    required this.end,
    this.isAllDay = false,
    this.blocksTime = true,
  });

  final String title;

  /// Real instants (any timezone flag); converted to IST by the sync.
  final DateTime start;
  final DateTime end;
  final bool isAllDay;

  /// False for cancelled events and ones marked "free" in the calendar app.
  final bool blocksTime;
}

/// The phone's calendars, behind an interface so tests can fake them.
abstract class CalendarSource {
  Future<CalendarAccess> access();

  /// Shows the system prompt if it hasn't been answered yet.
  Future<CalendarAccess> requestAccess();

  Future<List<DeviceCalendarInfo>> calendars();

  /// Events overlapping `[from, to)` in the given calendars.
  Future<List<DeviceEvent>> events(
    DateTime from,
    DateTime to,
    Set<String> calendarIds,
  );

  /// Opens Saarthi's page in the system Settings app.
  Future<void> openSettings();
}

/// The real phone calendars, through `device_calendar_plus` (EventKit on
/// iOS, the Calendar Provider on Android). Read only: nothing here writes.
class DeviceCalendarSource implements CalendarSource {
  dc.DeviceCalendar get _plugin => dc.DeviceCalendar.instance;

  static CalendarAccess _map(dc.CalendarPermissionStatus s) => switch (s) {
    dc.CalendarPermissionStatus.granted => CalendarAccess.granted,
    dc.CalendarPermissionStatus.notDetermined => CalendarAccess.notAsked,
    _ => CalendarAccess.denied,
  };

  @override
  Future<CalendarAccess> access() async => _map(await _plugin.hasPermissions());

  @override
  Future<CalendarAccess> requestAccess() async =>
      _map(await _plugin.requestPermissions());

  @override
  Future<List<DeviceCalendarInfo>> calendars() async => [
    for (final c in await _plugin.listCalendars())
      DeviceCalendarInfo(
        id: c.id,
        name: c.name,
        account: c.accountName,
        colorValue: c.color?.toARGB32(),
        isPrimary: c.isPrimary,
        readOnly: c.readOnly,
        hidden: c.hidden,
      ),
  ];

  @override
  Future<List<DeviceEvent>> events(
    DateTime from,
    DateTime to,
    Set<String> calendarIds,
  ) async {
    if (calendarIds.isEmpty) return const [];
    final events = await _plugin.listEvents(
      from,
      to,
      calendarIds: calendarIds.toList(),
    );
    return [
      for (final e in events)
        DeviceEvent(
          title: e.title,
          start: e.startDate,
          end: e.endDate,
          isAllDay: e.isAllDay,
          blocksTime:
              e.status != dc.EventStatus.canceled &&
              e.availability != dc.EventAvailability.free,
        ),
    ];
  }

  @override
  Future<void> openSettings() => _plugin.openAppSettings();
}
