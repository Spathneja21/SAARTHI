import '../../api/api_client.dart';
import '../../api/backend_time.dart';
import '../../api/dto/notification_dto.dart';

/// Which server notifications to fetch.
enum NotificationScope {
  /// Open and due now: the in-app inbox.
  due,

  /// Pending and still in the future: scheduled on the device.
  upcoming,
  all,
}

/// The backend's notification inbox (`/notifications`).
///
/// Every read also makes the server bring its generated rows up to date:
/// deadline reminders follow task edits, completion checks appear when a
/// session ends, and an unanswered check stretches the task on its own.
class NotificationRepository {
  NotificationRepository(this._api);

  final ApiClient _api;

  Future<List<ServerNotificationDto>> list(NotificationScope scope) async {
    final data =
        await _api.get('/notifications', query: {'scope': scope.name})
            as List<dynamic>;
    return data
        .cast<Map<String, dynamic>>()
        .map(ServerNotificationDto.fromJson)
        .toList();
  }

  /// A reminder the user asked for ("remind me to call mum at 6"). It comes
  /// back through [list] like the server's own, so it is scheduled on the
  /// device and answered the same way. With [taskId], `done` completes that
  /// task.
  Future<ServerNotificationDto> createReminder({
    required String title,
    required DateTime dueAt,
    String? body,
    String? taskId,
  }) async {
    final data =
        await _api.post(
              '/notifications',
              body: {
                'title': title,
                'kind': 'reminder',
                'due_at': formatBackendTime(dueAt),
                'body': ?body,
                'task_id': ?taskId,
                'actions': ['done', 'snooze'],
              },
            )
            as Map<String, dynamic>;
    return ServerNotificationDto.fromJson(data);
  }

  Future<ServerNotificationDto> markSeen(String id) => _post(id, 'seen');

  Future<ServerNotificationDto> dismiss(String id) => _post(id, 'dismiss');

  /// Answers with one of the notification's own [ServerNotificationDto.actions].
  /// `done` completes the linked task; `snooze` brings a reminder back later,
  /// or stretches the task for a completion check.
  Future<ServerNotificationDto> respond(String id, String action) async {
    final data =
        await _api.post('/notifications/$id/respond', body: {'action': action})
            as Map<String, dynamic>;
    return ServerNotificationDto.fromJson(data);
  }

  Future<ServerNotificationDto> _post(String id, String verb) async {
    final data =
        await _api.post('/notifications/$id/$verb') as Map<String, dynamic>;
    return ServerNotificationDto.fromJson(data);
  }
}
