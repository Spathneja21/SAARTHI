import 'package:flutter/foundation.dart';

import '../backend_time.dart';

/// What a server notification is about (`models.NotificationKind`).
enum ServerNotificationKind {
  /// 1 day / 3 hours / 1 hour before a task's deadline.
  deadlineReminder('deadline_reminder'),

  /// A general "remind me to …".
  reminder('reminder'),

  /// "Did you finish …?" once a task's last session has ended. Answering it
  /// has effects on the server: done completes the task, snooze stretches it
  /// by 30 minutes and re-plans around it.
  completionCheck('completion_check'),

  system('system'),

  /// A kind this version of the app does not know yet.
  unknown('unknown');

  const ServerNotificationKind(this.wire);
  final String wire;

  static ServerNotificationKind fromWire(String? s) =>
      values.where((k) => k.wire == s).firstOrNull ?? unknown;
}

enum ServerNotificationStatus {
  pending('pending'),
  seen('seen'),
  answered('answered'),
  dismissed('dismissed');

  const ServerNotificationStatus(this.wire);
  final String wire;

  static ServerNotificationStatus fromWire(String? s) =>
      values.where((k) => k.wire == s).firstOrNull ?? pending;

  /// Still waiting for the user.
  bool get isOpen => this == pending || this == seen;
}

/// One row of `GET /notifications`.
///
/// The server decides *what* to tell the user (deadline reminders, completion
/// checks); the phone decides *how*: future ones become local notifications,
/// due ones show in the in-app inbox.
@immutable
class ServerNotificationDto {
  const ServerNotificationDto({
    required this.id,
    required this.kind,
    required this.title,
    required this.dueAt,
    required this.status,
    this.taskId,
    this.body,
    this.actions = const [],
    this.response,
  });

  final String id;
  final String? taskId;
  final ServerNotificationKind kind;
  final String title;
  final String? body;

  /// IST wall clock, like every time from the backend.
  final DateTime dueAt;

  /// Answer buttons the server accepts in `respond`, e.g. `["done", "snooze"]`.
  final List<String> actions;
  final ServerNotificationStatus status;
  final String? response;

  factory ServerNotificationDto.fromJson(Map<String, dynamic> json) =>
      ServerNotificationDto(
        id: json['id'] as String,
        taskId: json['task_id'] as String?,
        kind: ServerNotificationKind.fromWire(json['kind'] as String?),
        title: json['title'] as String? ?? '',
        body: json['body'] as String?,
        dueAt: parseBackendTime(json['due_at'] as String),
        actions: [
          for (final a in (json['actions'] as List<dynamic>? ?? const []))
            a as String,
        ],
        status: ServerNotificationStatus.fromWire(json['status'] as String?),
        response: json['response'] as String?,
      );
}
