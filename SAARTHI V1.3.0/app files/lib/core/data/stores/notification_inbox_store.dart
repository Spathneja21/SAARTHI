import 'package:flutter/foundation.dart';

import '../../api/api_client.dart';
import '../../api/dto/notification_dto.dart';
import '../repositories/notification_repository.dart';

/// The server notifications that are due now and still unanswered: the bell on
/// Home. A banner the user swiped away, or one that fired while notifications
/// were off, can still be answered here.
class NotificationInboxStore extends ChangeNotifier {
  NotificationInboxStore(this._repo);

  final NotificationRepository _repo;

  List<ServerNotificationDto> _due = const [];
  List<ServerNotificationDto> get due => _due;

  /// Unanswered and not yet looked at, for the badge.
  int get unseenCount =>
      _due.where((n) => n.status == ServerNotificationStatus.pending).length;

  String? _error;
  String? get error => _error;

  /// Fetching also lets the server catch up: completion checks appear for
  /// sessions that ended, and ones left unanswered stretch their task.
  Future<void> load() async {
    try {
      _due = await _repo.list(NotificationScope.due);
      _error = null;
    } catch (e) {
      _error = e is ApiUnreachableException
          ? 'Cannot reach the server.'
          : 'Could not load notifications.';
    }
    notifyListeners();
  }

  /// Answers [n] with [action] and drops it from the inbox. Returns false on
  /// failure, with [error] set.
  Future<bool> respond(ServerNotificationDto n, String action) =>
      _act(n, () => _repo.respond(n.id, action));

  Future<bool> dismiss(ServerNotificationDto n) =>
      _act(n, () => _repo.dismiss(n.id));

  /// Marks every pending one as seen, when the inbox is opened.
  Future<void> markAllSeen() async {
    final pending = _due
        .where((n) => n.status == ServerNotificationStatus.pending)
        .toList();
    if (pending.isEmpty) return;
    try {
      final seen = {
        for (final n in pending) n.id: await _repo.markSeen(n.id),
      };
      _due = [for (final n in _due) seen[n.id] ?? n];
      notifyListeners();
    } catch (_) {
      // Only the badge depends on it; the next load corrects it.
    }
  }

  /// The open completion check for [taskId], if the server has one — what a
  /// check-in's buttons should answer.
  Future<ServerNotificationDto?> openCheckFor(String taskId) async {
    await load();
    return _due
        .where(
          (n) =>
              n.taskId == taskId &&
              n.kind == ServerNotificationKind.completionCheck &&
              n.status.isOpen,
        )
        .firstOrNull;
  }

  Future<bool> _act(
    ServerNotificationDto n,
    Future<ServerNotificationDto> Function() call,
  ) async {
    try {
      await call();
      _due = _due.where((d) => d.id != n.id).toList();
      _error = null;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = 'Cannot reach the server.';
    }
    notifyListeners();
    return false;
  }

  void clear() {
    _due = const [];
    _error = null;
    notifyListeners();
  }
}
