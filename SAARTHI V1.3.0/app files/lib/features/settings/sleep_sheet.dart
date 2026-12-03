import '../../core/services/telemetry.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/models/sleep_pattern.dart';
import '../../core/data/stores/commitment_store.dart';
import '../avatar/saarthi_avatar.dart';

/// "When do you usually sleep?"
///
/// Saarthi plans across the whole day, early mornings and late nights
/// included, so the user's sleep is what keeps tasks out of the night. The
/// answer is saved as "Sleep" fixed commitments (see [SleepPattern]).
class SleepSheet extends StatefulWidget {
  const SleepSheet({super.key, this.intro});

  /// Why the sheet is showing; the default explains the planner's new range.
  final String? intro;

  /// Shows the sheet. Resolves true once sleep is saved, false if dismissed.
  static Future<bool> show(BuildContext context, {String? intro}) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SleepSheet(intro: intro),
    );
    return saved ?? false;
  }

  @override
  State<SleepSheet> createState() => _SleepSheetState();
}

class _SleepSheetState extends State<SleepSheet> {
  late int _bed;
  late int _wake;
  late bool _weekend;
  late int _weekendBed;
  late int _weekendWake;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final current = context.read<CommitmentStore>().sleep;
    final p = current ?? SleepPattern.suggested;
    _bed = p.bedMinute;
    _wake = p.wakeMinute;
    _weekend = p.hasWeekend;
    _weekendBed = p.weekendBedMinute ?? SleepPattern.suggestedWeekendBed;
    _weekendWake = p.weekendWakeMinute ?? SleepPattern.suggestedWeekendWake;
  }

  SleepPattern get _pattern => SleepPattern(
    bedMinute: _bed,
    wakeMinute: _wake,
    weekendBedMinute: _weekend ? _weekendBed : null,
    weekendWakeMinute: _weekend ? _weekendWake : null,
  );

  Future<int?> _pick(int minute, String help) async {
    final t = await showTimePicker(
      context: context,
      helpText: help,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
    );
    return t == null ? null : t.hour * 60 + t.minute;
  }

  Future<void> _save() async {
    if (!_pattern.isValid) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final store = context.read<CommitmentStore>();
    final ok = await store.saveSleep(_pattern);
    if (!mounted) return;
    if (ok) {
      Telemetry.event('sleep_saved', {'weekend': _pattern.hasWeekend ? 1 : 0});
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _saving = false;
      _error = store.error ?? 'Could not save. Try again.';
    });
    store.clearError();
  }

  String _fmt(int minute) =>
      TimeOfDay(hour: minute ~/ 60, minute: minute % 60).format(context);

  static String _length(int bed, int wake) {
    final m = SleepPattern.lengthOf(bed, wake);
    final h = m ~/ 60, r = m % 60;
    return r == 0 ? '$h h' : '$h h $r min';
  }

  Widget _night({
    required String label,
    required int bed,
    required int wake,
    required ValueChanged<int> onBed,
    required ValueChanged<int> onWake,
  }) {
    final theme = Theme.of(context);
    final valid = SleepPattern.isValidNight(bed, wake);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
          child: Text(label, style: theme.textTheme.labelLarge),
        ),
        Row(
          children: [
            Expanded(
              child: _TimeTile(
                icon: Icons.bedtime_outlined,
                label: 'Bedtime',
                value: _fmt(bed),
                onTap: () async {
                  final m = await _pick(bed, 'Bedtime');
                  if (m != null) onBed(m);
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _TimeTile(
                icon: Icons.wb_twilight_outlined,
                label: 'Wake up',
                value: _fmt(wake),
                onTap: () async {
                  final m = await _pick(wake, 'Wake up');
                  if (m != null) onWake(m);
                },
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: Text(
            valid
                ? '${_length(bed, wake)} of sleep'
                : 'A night should be between 3 and 14 hours.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: valid
                  ? theme.colorScheme.onSurface.withValues(alpha: 0.6)
                  : theme.colorScheme.error,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(
              child: SaarthiAvatar(size: 64, mood: AvatarMood.sleepy),
            ),
            const SizedBox(height: 12),
            Text(
              'When do you usually sleep?',
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              widget.intro ??
                  'Saarthi can now plan early mornings and late nights too. '
                      'Tell it when you sleep and it will keep that time free.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            _night(
              label: _weekend ? 'Sunday to Thursday nights' : 'Every night',
              bed: _bed,
              wake: _wake,
              onBed: (m) => setState(() => _bed = m),
              onWake: (m) => setState(() => _wake = m),
            ),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: const Text('Different on weekends'),
              value: _weekend,
              onChanged: (v) => setState(() => _weekend = v),
            ),
            if (_weekend)
              _night(
                label: 'Friday and Saturday nights',
                bed: _weekendBed,
                wake: _weekendWake,
                onBed: (m) => setState(() => _weekendBed = m),
                onWake: (m) => setState(() => _weekendWake = m),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving || !_pattern.isValid ? null : _save,
              child: _saving
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimeTile extends StatelessWidget {
  const _TimeTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: theme.textTheme.labelSmall),
                    Text(value, style: theme.textTheme.titleMedium),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
