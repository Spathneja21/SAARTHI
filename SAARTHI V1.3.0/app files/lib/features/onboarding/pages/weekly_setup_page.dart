import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/data/stores/commitment_store.dart';
import '../../../shared/widgets/page_shell.dart';
import '../../../shared/theme/shapes.dart';
import '../../../shared/widgets/jelly_slider.dart';

/// Collects the user's fixed weekly commitments.
///
/// These now go to the server as `fixed_commitments` rather than into local
/// storage, because they are what CP-SAT treats as immovable when deciding
/// where tasks fit. Kept locally, the scheduler could never see them — and
/// before this, every user was scheduled around one hardcoded timetable.
class WeeklySetupPage extends StatefulWidget {
  const WeeklySetupPage({
    super.key,
    this.onFinish,
    this.onSlotAdded,
    this.onSlotFailed,
    this.titleEndInset = 0,
  });

  /// When provided, a "Finish setup" button is shown at the bottom of the
  /// page (onboarding context). Left null when this page is reused as a
  /// standalone schedule editor (e.g. from the home screen).
  final VoidCallback? onFinish;

  /// Called after a slot was saved, or failed to save. Onboarding uses these
  /// to have Enzo react; the standalone editor leaves them null.
  final VoidCallback? onSlotAdded;
  final VoidCallback? onSlotFailed;

  /// Room kept clear at the end of the title's line, for something drawn over
  /// the page's top-right corner (Enzo, in onboarding).
  final double titleEndInset;

  @override
  State<WeeklySetupPage> createState() => _WeeklySetupPageState();
}

class _WeeklySetupPageState extends State<WeeklySetupPage> {
  int _selectedWeekday = DateTime.now().weekday;

  @override
  Widget build(BuildContext context) {
    const title = 'Set your fixed weekly schedule';
    return PageShell(
      title: title,
      titleWidget: widget.titleEndInset > 0
          ? Padding(
              padding: EdgeInsets.only(right: widget.titleEndInset),
              child: Text(
                title,
                style: Theme.of(context).textTheme.displaySmall,
              ),
            )
          : null,
      child: Consumer<CommitmentStore>(
        builder: (context, store, child) {
          final entries = store.weeklyForDartWeekday(_selectedWeekday);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'These items repeat every week.',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              const SizedBox(height: 12),
              _WeekdaySelector(
                selectedWeekday: _selectedWeekday,
                onChanged: (value) {
                  setState(() {
                    _selectedWeekday = value;
                  });
                },
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: store.isLoading
                    ? null
                    : () => _showAddWeeklyEntryDialog(context),
                icon: const Icon(Icons.add),
                label: const Text('Add fixed slot'),
              ),
              const SizedBox(height: 12),
              if (entries.isEmpty)
                Text(
                  'No fixed slots added for ${_weekdayLabel(_selectedWeekday)}.',
                  style: Theme.of(context).textTheme.bodyMedium,
                )
              else
                ...entries.map(
                  (entry) => Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      title: Text(entry.title),
                      subtitle: Text(
                        '${entry.startTime.format(context)} - ${entry.endTime.format(context)}',
                      ),
                      trailing: IconButton(
                        onPressed: () => _remove(entry.id),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                  ),
                ),
              if (widget.onFinish != null) ...[
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: widget.onFinish,
                    child: const Text('Finish setup'),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _showAddWeeklyEntryDialog(BuildContext context) async {
    final titleController = TextEditingController();
    final now = TimeOfDay.now();
    var startTime = TimeOfDay(hour: now.hour, minute: 0);
    var duration = 60;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text('Add fixed slot • ${_weekdayLabel(_selectedWeekday)}'),
          content: StatefulBuilder(
            builder: (context, setDialogState) {
              final startMinute = startTime.hour * 60 + startTime.minute;
              final maxDuration = _maxDurationFrom(startMinute);
              final fits = maxDuration >= _minDuration;
              if (fits) duration = duration.clamp(_minDuration, maxDuration);
              final theme = Theme.of(context);

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: titleController,
                    // Slot names are short labels ("Class", "Gym"), so the
                    // keyboard's suggestion bar only got in the way, and
                    // popping in and out it made the dialog jump. On iOS the
                    // bar is tied to autocorrect, so both are off.
                    autocorrect: false,
                    enableSuggestions: false,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.done,
                    decoration: const InputDecoration(hintText: 'Task name'),
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Start time'),
                    trailing: Text(startTime.format(context)),
                    onTap: () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: startTime,
                      );
                      if (picked == null) {
                        return;
                      }
                      // The duration is kept, then clamped on rebuild if the
                      // new start leaves less room before midnight.
                      setDialogState(() => startTime = picked);
                    },
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Duration', style: theme.textTheme.bodyLarge),
                      Text(
                        fits ? _durationLabel(duration) : '—',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  // Replaces an end-time picker: a length is what people
                  // think in for a class or a shift, and the end follows.
                  JellySlider(
                    value: (fits ? duration : _minDuration).toDouble(),
                    min: _minDuration.toDouble(),
                    max: (fits ? maxDuration : _minDuration + _step).toDouble(),
                    divisions: fits
                        ? (maxDuration - _minDuration) ~/ _step
                        : null,
                    color: theme.colorScheme.primary,
                    semanticLabel: 'Duration',
                    valueLabel: (v) => _durationLabel(v.round()),
                    onChanged: fits
                        ? (v) => setDialogState(() => duration = v.round())
                        : null,
                  ),
                  Text(
                    fits
                        ? 'Ends at ${_endLabel(context, startMinute + duration)}'
                        : 'Starts too late for a $_minDuration-minute slot. '
                              'Pick an earlier start.',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: fits
                          ? theme.colorScheme.onSurface.withValues(alpha: 0.6)
                          : theme.colorScheme.error,
                    ),
                  ),
                ],
              );
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                final title = titleController.text.trim();
                if (title.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Please enter a task name.')),
                  );
                  return;
                }
                final startMinute = startTime.hour * 60 + startTime.minute;
                if (_maxDurationFrom(startMinute) < _minDuration) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Pick an earlier start time.'),
                    ),
                  );
                  return;
                }

                Navigator.of(dialogContext).pop();
                _add(title, startTime, duration);
              },
              child: const Text('Add'),
            ),
          ],
        );
      },
    );
  }

  static const int _minDuration = 15;
  static const int _step = 15;

  /// Longest slot, in whole steps, that still ends by midnight: capped at 12
  /// hours, since the backend stores a weekly slot within a single day.
  static int _maxDurationFrom(int startMinute) {
    final untilMidnight = 1440 - startMinute;
    final capped = untilMidnight < 720 ? untilMidnight : 720;
    return capped - (capped - _minDuration) % _step;
  }

  static String _durationLabel(int minutes) {
    if (minutes < 60) return '${minutes}m';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '${h}h' : '${h}h ${m}m';
  }

  static String _endLabel(BuildContext context, int endMinute) {
    if (endMinute >= 1440) return 'midnight';
    return TimeOfDay(
      hour: endMinute ~/ 60,
      minute: endMinute % 60,
    ).format(context);
  }

  Future<void> _add(String title, TimeOfDay start, int durationMinutes) async {
    final store = context.read<CommitmentStore>();
    final ok = await store.addWeekly(
      title: title,
      dartWeekday: _selectedWeekday,
      start: start,
      durationMinutes: durationMinutes,
    );
    if (!mounted) return;
    if (ok) {
      widget.onSlotAdded?.call();
    } else {
      widget.onSlotFailed?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(store.error ?? 'Could not save that slot.')),
      );
      store.clearError();
    }
  }

  Future<void> _remove(String id) async {
    final store = context.read<CommitmentStore>();
    final ok = await store.remove(id);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(store.error ?? 'Could not remove that slot.')),
      );
      store.clearError();
    }
  }

  String _weekdayLabel(int weekday) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days[weekday - 1];
  }
}

class _WeekdaySelector extends StatelessWidget {
  const _WeekdaySelector({
    required this.selectedWeekday,
    required this.onChanged,
  });

  final int selectedWeekday;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    // Two letters, not three. Seven cells across a 24pt-padded page leaves
    // about 37pt of label room, and 'Wed' at a readable weight needs nearly
    // all of it — so three-letter labels had to be shrunk to fit and came out
    // small. Two letters need roughly 22pt, which leaves room to set the type
    // larger than it was originally. Single letters would be shorter still,
    // but two Ts and two Ss are ambiguous without a column header.
    const days = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];
    final theme = Theme.of(context);

    // Seven equal columns, not a Wrap of chips.
    //
    // A ChoiceChip sizes to its own label, so 'Mon' and 'Wed' came out wider
    // than 'Fri' and 'Sat' purely on glyph widths. The selected chip also drew
    // a checkmark the others did not, making it wider still — which moved the
    // point where the Wrap broke every time the selection changed, so the days
    // shuffled between the two rows as you tapped. Fixed columns can do none
    // of that: every day is the same width and the row never reflows.
    return Row(
      children: List<Widget>.generate(days.length, (index) {
        final weekday = index + 1;
        final selected = weekday == selectedWeekday;
        return Expanded(
          child: Padding(
            padding: EdgeInsets.only(right: index == days.length - 1 ? 0 : 6),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                customBorder: AppShapes.squircle(12),
                onTap: () => onChanged(weekday),
                child: Container(
                  height: 44,
                  alignment: Alignment.center,
                  decoration: AppShapes.decoration(
                    radius: 12,
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.surface,
                    side: BorderSide(
                      color: selected
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurface.withValues(alpha: 0.12),
                    ),
                  ),
                  // Scales the label down rather than letting it overflow:
                  // a seventh of the width is not much room once the user's
                  // text size is turned up.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        days[index],
                        maxLines: 1,
                        style: theme.textTheme.titleMedium?.copyWith(
                          // Matches the option chips in the task editor:
                          // selection is shown by fill, not by weight.
                          fontWeight: FontWeight.w500,
                          color: selected
                              ? theme.colorScheme.onPrimary
                              : theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}
