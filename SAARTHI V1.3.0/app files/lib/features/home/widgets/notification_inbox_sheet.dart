import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../core/api/dto/notification_dto.dart';
import '../../../core/data/stores/notification_inbox_store.dart';
import '../../../shared/theme/shapes.dart';

/// The bell's sheet: server notifications that are due and still unanswered.
///
/// [onAnswered] runs after an answer that changed a task (done, more time), so
/// the caller can refresh the timeline.
class NotificationInboxSheet extends StatelessWidget {
  const NotificationInboxSheet({
    super.key,
    required this.onAnswered,
    this.onNewReminder,
  });

  final Future<void> Function() onAnswered;

  /// "New reminder" in the header, for one not tied to a task.
  final VoidCallback? onNewReminder;

  static Future<void> show(
    BuildContext context, {
    required Future<void> Function() onAnswered,
    VoidCallback? onNewReminder,
  }) {
    final inbox = context.read<NotificationInboxStore>();
    inbox.markAllSeen();
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => ChangeNotifierProvider.value(
        value: inbox,
        child: NotificationInboxSheet(
          onAnswered: onAnswered,
          onNewReminder: onNewReminder,
        ),
      ),
    );
  }

  /// What each server answer is called on a button. Snooze means something
  /// different on a completion check: the task gets 30 more minutes.
  static String labelFor(ServerNotificationDto n, String action) =>
      switch (action) {
        'done' => 'Done',
        'snooze' when n.kind == ServerNotificationKind.completionCheck =>
          '30 more min',
        'snooze' => 'Remind me in 1 h',
        'not_yet' => 'Not yet',
        _ => action.replaceAll('_', ' '),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inbox = context.watch<NotificationInboxStore>();
    final items = inbox.due;

    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.all(12),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        decoration: AppShapes.decoration(
          radius: 18,
          color: theme.colorScheme.surface,
        ),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: AppShapes.decoration(
                  radius: 2,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.15),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Waiting for you',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (onNewReminder != null)
                  TextButton.icon(
                    key: const ValueKey('new-reminder'),
                    onPressed: onNewReminder,
                    icon: const Icon(Icons.alarm_add_outlined, size: 18),
                    label: const Text('New reminder'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    inbox.error ?? "You're all caught up.",
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const Divider(height: 20),
                  itemBuilder: (_, i) => _InboxItem(
                    notification: items[i],
                    onAnswer: (action) async {
                      final ok = await inbox.respond(items[i], action);
                      if (ok) await onAnswered();
                    },
                    onDismiss: () => inbox.dismiss(items[i]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _InboxItem extends StatelessWidget {
  const _InboxItem({
    required this.notification,
    required this.onAnswer,
    required this.onDismiss,
  });

  final ServerNotificationDto notification;
  final Future<void> Function(String action) onAnswer;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final n = notification;
    final icon = switch (n.kind) {
      ServerNotificationKind.completionCheck => Icons.task_alt,
      ServerNotificationKind.deadlineReminder => Icons.flag_outlined,
      _ => Icons.notifications_none,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: theme.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    n.title,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (n.body != null && n.body!.isNotEmpty)
                    Text(n.body!, style: theme.textTheme.bodySmall),
                  Text(
                    DateFormat('EEE h:mm a').format(n.dueAt),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Dismiss',
              visualDensity: VisualDensity.compact,
              onPressed: onDismiss,
              icon: const Icon(Icons.close, size: 18),
            ),
          ],
        ),
        if (n.actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final a in n.actions)
                  a == 'done'
                      ? FilledButton.tonal(
                          onPressed: () => onAnswer(a),
                          child: Text(NotificationInboxSheet.labelFor(n, a)),
                        )
                      : OutlinedButton(
                          onPressed: () => onAnswer(a),
                          child: Text(NotificationInboxSheet.labelFor(n, a)),
                        ),
              ],
            ),
          ),
      ],
    );
  }
}
