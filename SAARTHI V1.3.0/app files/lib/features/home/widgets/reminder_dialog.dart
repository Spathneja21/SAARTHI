import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// What [ReminderDialog] returns: the words to show and when.
class ReminderRequest {
  const ReminderRequest(this.title, this.at);
  final String title;

  /// IST wall clock.
  final DateTime at;
}

/// "Remind me…": a line of text and a time. Used for a task (the title is
/// pre-filled) and for a free-standing reminder from the inbox.
class ReminderDialog extends StatefulWidget {
  const ReminderDialog({super.key, required this.now, this.initialTitle});

  /// IST wall clock; the picker starts an hour from it.
  final DateTime now;
  final String? initialTitle;

  static Future<ReminderRequest?> show(
    BuildContext context, {
    required DateTime now,
    String? initialTitle,
  }) => showDialog<ReminderRequest>(
    context: context,
    builder: (_) => ReminderDialog(now: now, initialTitle: initialTitle),
  );

  @override
  State<ReminderDialog> createState() => _ReminderDialogState();
}

class _ReminderDialogState extends State<ReminderDialog> {
  late final _title = TextEditingController(text: widget.initialTitle ?? '');
  late DateTime _at = DateTime(
    widget.now.year,
    widget.now.month,
    widget.now.day,
    widget.now.hour + 1,
  );

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final day = await showDatePicker(
      context: context,
      initialDate: _at,
      firstDate: DateTime(widget.now.year, widget.now.month, widget.now.day),
      lastDate: widget.now.add(const Duration(days: 365)),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _at.hour, minute: _at.minute),
    );
    if (time == null) return;
    setState(
      () =>
          _at = DateTime(day.year, day.month, day.day, time.hour, time.minute),
    );
  }

  void _save() {
    final title = _title.text.trim();
    if (title.isEmpty) return;
    if (!_at.isAfter(widget.now)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pick a time that is still ahead')),
      );
      return;
    }
    Navigator.pop(context, ReminderRequest(title, _at));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Remind me'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('reminder-title'),
            controller: _title,
            autofocus: widget.initialTitle == null,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'About',
              hintText: 'e.g., Call the bank',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          ListTile(
            key: const ValueKey('reminder-time'),
            contentPadding: EdgeInsets.zero,
            title: const Text('When'),
            subtitle: Text(DateFormat('EEE d MMM, h:mm a').format(_at)),
            trailing: const Icon(Icons.alarm),
            onTap: _pick,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('reminder-save'),
          onPressed: _title.text.trim().isEmpty ? null : _save,
          child: const Text('Set reminder'),
        ),
      ],
    );
  }
}
