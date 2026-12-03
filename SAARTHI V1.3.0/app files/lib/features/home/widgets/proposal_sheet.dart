import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/data/schedule_diff.dart';
import '../../../shared/theme/shapes.dart';
import 'plan_changes_sheet.dart' show describeWhen;

/// One task's proposed time: the sessions the planner just placed for it.
class Proposal {
  const Proposal({
    required this.taskId,
    required this.title,
    required this.sessions,
    this.deadline,
  });

  final String taskId;
  final String title;
  final List<SessionSpan> sessions;
  final DateTime? deadline;

  /// Some of it lands after the deadline (the planner does that rather than
  /// drop a task).
  bool get late =>
      deadline != null && sessions.any((s) => s.end.isAfter(deadline!));
}

/// The answer from [ProposalSheet].
sealed class ProposalAnswer {
  const ProposalAnswer();
}

/// Keep every proposed time shown.
class KeepAll extends ProposalAnswer {
  const KeepAll();
}

/// Change this task's time (the others stay proposed).
class ChangeOne extends ProposalAnswer {
  const ChangeOne(this.taskId);
  final String taskId;
}

/// "Session time" for a proposal row, e.g. "Tomorrow 4:00 PM – 5:00 PM".
String describeSpan(SessionSpan s, {DateTime? now}) =>
    '${describeWhen(s.start, now: now)} – ${DateFormat('h:mm a').format(s.end)}';

/// "Saarthi suggests": where the planner would put new tasks, before the user
/// takes it as their plan. Only times for these tasks are shown because
/// nothing else moved (the run was limited to them).
class ProposalSheet extends StatelessWidget {
  const ProposalSheet({super.key, required this.proposals});

  final List<Proposal> proposals;

  /// Null when closed without an answer: the times stay proposed.
  static Future<ProposalAnswer?> show(
    BuildContext context, {
    required List<Proposal> proposals,
  }) => showModalBottomSheet<ProposalAnswer>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => ProposalSheet(proposals: proposals),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final one = proposals.length == 1;
    return SafeArea(
      top: false,
      child: Container(
        key: const ValueKey('proposal-sheet'),
        margin: const EdgeInsets.all(12),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.75,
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
                Icon(Icons.auto_awesome, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text('Saarthi suggests', style: theme.textTheme.titleLarge),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'The best ${one ? 'time' : 'times'} around what you already '
              'have planned. Nothing else moved.',
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: proposals.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final p = proposals[i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                p.title,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              for (final s in p.sessions)
                                Text(
                                  describeSpan(s),
                                  style: theme.textTheme.bodyMedium,
                                ),
                              if (p.late)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    'After its deadline '
                                    '(${describeWhen(p.deadline!)}): there was '
                                    'no free time before it.',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.error,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        TextButton(
                          key: ValueKey('proposal-change-${p.taskId}'),
                          onPressed: () =>
                              Navigator.pop(context, ChangeOne(p.taskId)),
                          child: const Text('Change'),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey('proposal-keep'),
                onPressed: () => Navigator.pop(context, const KeepAll()),
                child: Text(one ? 'Keep it' : 'Keep all'),
              ),
            ),
            Center(
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Decide later'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
