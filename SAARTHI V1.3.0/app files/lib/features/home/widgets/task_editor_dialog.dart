import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/dto/task_dto.dart';
import '../../../shared/theme/category_palette.dart';
import '../../../shared/theme/shapes.dart';
import '../../../shared/widgets/jelly_slider.dart';

/// Collects what the scheduler needs to place a task.
///
/// Two fields are new and not optional: **category** and **energy**. They are
/// not decoration — `category` is a training feature for both ML models, and
/// `energy` is matched against an energy curve peaking around 10am to decide
/// *when* in the day a task should land. Without them the scheduler is guessing.
///
/// Two fields were deliberately removed:
///
///   * *Flexibility* — the backend has no such field; it infers flexibility from
///     duration. A control that changes nothing is worse than no control.
///   * *Which day the task sits on* — that is the scheduler's entire job. The
///     user supplies a deadline and a duration; CP-SAT returns the day and hour.
/// Creates a task, or edits one that already exists.
///
/// One widget for both because the fields are identical — a separate edit form
/// would be the same seven controls kept in step by hand.
class TaskEditorDialog extends StatefulWidget {
  /// The `initial…` values pre-fill the form — a voice command uses them so the
  /// user reviews what was heard instead of typing it. Any left null keeps the
  /// form's usual default.
  const TaskEditorDialog.create({
    super.key,
    required DateTime this.initialDate,
    required this.onCreate,
    this.initialTitle,
    this.initialDuration,
    this.initialPriority,
    this.initialDeadline,
    this.initialFixedStart,
    this.note,
  }) : task = null,
       onUpdate = null;

  /// [initialDeadline] replaces the task's own deadline in the form, so saving
  /// sends it as a change — how "move gym to Saturday" becomes an edit.
  const TaskEditorDialog.edit({
    super.key,
    required TaskDto this.task,
    required this.onUpdate,
    this.initialDeadline,
    this.note,
  }) : initialDate = null,
       onCreate = null,
       initialTitle = null,
       initialDuration = null,
       initialPriority = null,
       initialFixedStart = null;

  /// Seeds the deadline date picker only — it does not decide where the task
  /// lives on the timeline. Null when editing, where the task's own deadline
  /// seeds it instead.
  final DateTime? initialDate;

  final String? initialTitle;

  /// Minutes. Snapped to the duration slider's 15-minute steps.
  final int? initialDuration;

  /// 1-5.
  final int? initialPriority;

  /// Date *and* time; wins over [initialDate] and the task's own deadline.
  final DateTime? initialDeadline;

  /// Pre-fills "Do it at a set time" — a start the user said out loud ("gym at
  /// 6 PM"). Creating only.
  final DateTime? initialFixedStart;

  /// Shown above the form, e.g. what a voice command was heard as.
  final String? note;

  /// The task being edited, or null when creating.
  final TaskDto? task;

  final void Function(TaskCreateRequest request)? onCreate;

  /// Receives a patch of **only the fields that actually changed**, so an edit
  /// never silently rewrites values the user did not touch.
  final void Function(TaskUpdateRequest request)? onUpdate;

  bool get isEditing => task != null;

  /// The longest a task can be set to here: 12 hours (the backend allows 24).
  /// Longer work is better as several tasks, and the planner splits anything
  /// over 90 minutes into sessions anyway.
  static const maxDuration = 720;

  /// Fits [minutes] onto the duration slider: 15 to [maxDuration] in 15-minute
  /// steps. A spoken "40 minutes" becomes 45 rather than a value the slider
  /// cannot show.
  static int snapDuration(int minutes) =>
      ((minutes / 15).round() * 15).clamp(15, maxDuration);

  @override
  State<TaskEditorDialog> createState() => _TaskEditorDialogState();
}

class _TaskEditorDialogState extends State<TaskEditorDialog> {
  late TextEditingController _titleController;
  late TextEditingController _notesController;
  late DateTime _deadline;
  late TimeOfDay _deadlineTime;

  /// Off: no deadline. The planner then treats it as due in a week.
  bool _hasDeadline = true;
  int _duration = 60;
  PriorityLevel _priority = PriorityLevel.medium;
  TaskCategory _category = TaskCategory.deepWork;
  EnergyLevel _energy = EnergyLevel.medium;

  /// "Do it at a set time": the task is booked there and never moved by the
  /// planner. Off = the planner picks the time before the deadline.
  bool _atFixedTime = false;
  late DateTime _fixedStart;

  @override
  void initState() {
    super.initState();
    final task = widget.task;
    _titleController = TextEditingController(
      text: task?.title ?? widget.initialTitle ?? '',
    );
    _notesController = TextEditingController(text: task?.description ?? '');
    if (task != null) {
      _category = task.category;
      _energy = task.energyRequirement;
      _duration = task.estimatedDuration;
      _priority = PriorityLevel.fromStored(task.priority);
      _hasDeadline = task.deadline != null || widget.initialDeadline != null;
    }
    if (widget.initialDuration != null) {
      _duration = TaskEditorDialog.snapDuration(widget.initialDuration!);
    }
    if (widget.initialPriority != null) {
      // Voice parses on its own 1–5 scale.
      _priority = PriorityLevel.fromVoice(widget.initialPriority!);
    }
    // A deadline the caller supplies wins, then the task's own; otherwise the
    // date the caller seeded, at the usual 14:00.
    final exact = widget.initialDeadline ?? task?.deadline;
    final seed = exact ?? widget.initialDate ?? DateTime.now();
    _deadline = seed;
    _deadlineTime = exact != null
        ? TimeOfDay(hour: seed.hour, minute: seed.minute)
        : const TimeOfDay(hour: 14, minute: 0);

    final spoken = widget.initialFixedStart;
    final now = DateTime.now();
    _atFixedTime = spoken != null && spoken.isAfter(now);
    _fixedStart =
        spoken ?? DateTime(now.year, now.month, now.day, now.hour + 1);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  /// Lays options out in equal-width columns.
  ///
  /// A plain Wrap sizes each chip to its own label, so 'Deep work' and
  /// 'Admin' came out different widths and the rows broke wherever the text
  /// happened to run out of room. Fixed cells give straight columns whatever
  /// the labels say. Three columns divides the six categories evenly; the five
  /// energy levels leave one gap, which reads as a grid rather than as the
  /// ragged edge a Wrap produced.
  static const int _optionColumns = 3;
  static const double _optionSpacing = 8;

  /// Explicit rows of Expanded cells rather than a LayoutBuilder.
  ///
  /// LayoutBuilder cannot answer intrinsic-dimension queries, and the dialog
  /// measures the intrinsic width of its content — so asking one for the cell
  /// width threw during layout. A Flex can answer those, and Expanded divides
  /// the row evenly without needing to know the width at all.
  Widget _optionGrid(List<Widget> items) {
    final rows = <Widget>[];
    for (var start = 0; start < items.length; start += _optionColumns) {
      final cells = <Widget>[];
      for (var column = 0; column < _optionColumns; column++) {
        if (column > 0) cells.add(const SizedBox(width: _optionSpacing));
        final index = start + column;
        // An empty cell pads a short final row so its chips keep the same
        // width as the rows above, instead of stretching across the gap.
        cells.add(
          Expanded(
            child: index < items.length
                ? items[index]
                : const SizedBox.shrink(),
          ),
        );
      }
      if (rows.isNotEmpty) rows.add(const SizedBox(height: _optionSpacing));
      rows.add(Row(children: cells));
    }
    return Column(children: rows);
  }

  Widget _optionChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        customBorder: AppShapes.squircle(12),
        onTap: onTap,
        child: Container(
          height: 40,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6),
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
          // Scaled down rather than ellipsised: 'Deep wo…' is worse than the
          // same label a point smaller.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              style: theme.textTheme.bodyMedium?.copyWith(
                // Lighter than the section label above, and the same whether
                // selected or not — the blue fill and white ink already carry
                // the state, so weight would only restate it.
                fontWeight: FontWeight.w500,
                color: selected
                    ? theme.colorScheme.onPrimary
                    : theme.colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionLabel(String text, {String? hint}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          // The section label is the heavier of the two. It names the group;
          // the options inside it are the content, and content read bolder
          // than its own heading inverts the hierarchy.
          Text(
            text,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          if (hint != null) ...[
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                hint,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// A small pill showing the current value of a slider, matching the badge
  /// already used for priority.
  Widget _valueBadge(String text) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: AppShapes.decoration(
        radius: 6,
        color: theme.colorScheme.primary.withValues(alpha: 0.12),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AlertDialog(
      title: Text(widget.isEditing ? 'Edit task' : 'Create task'),
      // 580, not 560: the label inset above adds 10px of content, and a fixed
      // height would simply move the clipping from the top of the form to the
      // bottom of it.
      constraints: const BoxConstraints(maxWidth: 350, maxHeight: 580),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Room for the floating label. On an outlined field the raised
            // label straddles the top border, so half of it paints above the
            // field's own box — and as the first child of a scroll view, that
            // half fell outside the viewport and was clipped in two.
            if (widget.note != null) ...[
              _noteBanner(theme, widget.note!),
              const SizedBox(height: 12),
            ],
            const SizedBox(height: 10),
            TextField(
              controller: _titleController,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Task name',
                hintText: 'e.g., Prep meeting',
              ),
            ),
            const SizedBox(height: 20),

            // ── Category ──────────────────────────────────────────────────
            _sectionLabel('Category'),
            _optionGrid(
              TaskCategory.values
                  .map(
                    (c) => _optionChip(
                      label: c.label,
                      selected: _category == c,
                      onTap: () => setState(() => _category = c),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 20),

            // ── Energy ────────────────────────────────────────────────────
            _sectionLabel('Energy needed', hint: 'picks the time of day'),
            _optionGrid(
              EnergyLevel.values
                  .map(
                    (e) => _optionChip(
                      label: e.label,
                      selected: _energy == e,
                      onTap: () => setState(() => _energy = e),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 20),

            // ── Duration ──────────────────────────────────────────────────
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Duration',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                _valueBadge(_durationLabel(_duration)),
              ],
            ),
            // Tinted with the chosen category, so the bar changes colour as a
            // category is picked, matching the block the task will become.
            JellySlider(
              value: _duration.toDouble(),
              min: 15,
              max: TaskEditorDialog.maxDuration.toDouble(),
              divisions: (TaskEditorDialog.maxDuration - 15) ~/ 15,
              color: CategoryPalette.of(context, _category),
              semanticLabel: 'Duration',
              valueLabel: (v) => _durationLabel(v.round()),
              onChanged: (value) => setState(() => _duration = value.round()),
            ),
            const SizedBox(height: 8),

            // ── Priority ──────────────────────────────────────────────────
            _sectionLabel('Priority'),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<PriorityLevel>(
                key: const ValueKey('priority-levels'),
                showSelectedIcon: false,
                segments: [
                  for (final level in PriorityLevel.values)
                    ButtonSegment(value: level, label: Text(level.label)),
                ],
                selected: {_priority},
                onSelectionChanged: (v) => setState(() => _priority = v.first),
              ),
            ),
            const SizedBox(height: 20),

            // ── When ──────────────────────────────────────────────────────
            // Creating only: an existing task is moved with Move instead.
            if (!widget.isEditing) ...[
              SwitchListTile(
                key: const ValueKey('fixed-time-switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Do it at a set time'),
                subtitle: Text(
                  _atFixedTime
                      ? 'Booked then. Saarthi won\'t move it.'
                      : 'Off: Saarthi picks the best time before the deadline',
                ),
                value: _atFixedTime,
                onChanged: (v) => setState(() => _atFixedTime = v),
              ),
              if (_atFixedTime)
                ListTile(
                  key: const ValueKey('fixed-time-pick'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Starts'),
                  subtitle: Text(
                    DateFormat('EEE d MMM, h:mm a').format(_fixedStart),
                  ),
                  trailing: const Icon(Icons.event_available_outlined),
                  onTap: _pickFixedStart,
                ),
              const SizedBox(height: 12),
            ],

            // ── Deadline ──────────────────────────────────────────────────
            _sectionLabel('Deadline', hint: 'not when it runs'),
            SwitchListTile(
              key: const ValueKey('deadline-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Has a deadline'),
              subtitle: _hasDeadline
                  ? null
                  : const Text('Off: Saarthi fits it in within the next week'),
              value: _hasDeadline,
              onChanged: (v) => setState(() => _hasDeadline = v),
            ),
            if (_hasDeadline) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Date'),
                subtitle: Text(DateFormat('MMM d, yyyy').format(_deadline)),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: () async {
                  final selected = await showDatePicker(
                    context: context,
                    initialDate: _deadline,
                    firstDate: DateTime.now().subtract(const Duration(days: 1)),
                    lastDate: DateTime(2100),
                  );
                  if (selected != null) {
                    setState(() => _deadline = selected);
                  }
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Time'),
                subtitle: Text(
                  '${_deadlineTime.hour.toString().padLeft(2, '0')}:'
                  '${_deadlineTime.minute.toString().padLeft(2, '0')}',
                ),
                trailing: const Icon(Icons.schedule),
                onTap: () async {
                  final selected = await showTimePicker(
                    context: context,
                    initialTime: _deadlineTime,
                  );
                  if (selected != null) {
                    setState(() => _deadlineTime = selected);
                  }
                },
              ),
            ],
            const SizedBox(height: 12),

            // ── Notes ─────────────────────────────────────────────────────
            TextField(
              key: const ValueKey('notes-field'),
              controller: _notesController,
              minLines: 1,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Notes (optional)',
                hintText: 'Links, steps, anything to remember',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _submit,
          child: Text(widget.isEditing ? 'Save' : 'Create'),
        ),
      ],
    );
  }

  Future<void> _pickFixedStart() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: _fixedStart.isBefore(now) ? now : _fixedStart,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(2100),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: _fixedStart.hour,
        minute: _fixedStart.minute,
      ),
    );
    if (time == null) return;
    setState(
      () => _fixedStart = DateTime(
        day.year,
        day.month,
        day.day,
        time.hour,
        time.minute,
      ),
    );
  }

  static String _durationLabel(int minutes) {
    if (minutes < 60) return '${minutes}m';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '${h}h' : '${h}h ${m}m';
  }

  Widget _noteBanner(ThemeData theme, String text) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: AppShapes.decoration(
        radius: 12,
        color: theme.colorScheme.primary.withValues(alpha: 0.08),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.mic_none, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
  }

  void _submit() {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please enter a task name')));
      return;
    }

    if (widget.task == null &&
        _atFixedTime &&
        !_fixedStart.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pick a start time that is still ahead')),
      );
      return;
    }

    final deadline = DateTime(
      _deadline.year,
      _deadline.month,
      _deadline.day,
      _deadlineTime.hour,
      _deadlineTime.minute,
    );

    final notes = _notesController.text.trim();
    final task = widget.task;
    if (task == null) {
      widget.onCreate!(
        TaskCreateRequest(
          title: title,
          category: _category,
          energyRequirement: _energy,
          estimatedDuration: _duration,
          priority: _priority.value,
          deadline: _hasDeadline ? deadline : null,
          description: notes.isEmpty ? null : notes,
          fixedStart: _atFixedTime ? _fixedStart : null,
        ),
      );
      return;
    }

    // Only what changed. The backend answers 422 to an empty patch, and sending
    // every field back would overwrite anything altered elsewhere since this
    // dialog opened.
    widget.onUpdate!(
      TaskUpdateRequest(
        title: title == task.title ? null : title,
        category: _category == task.category ? null : _category,
        energyRequirement: _energy == task.energyRequirement ? null : _energy,
        estimatedDuration: _duration == task.estimatedDuration
            ? null
            : _duration,
        // Only when the level changed: a stored 4 reads as Medium, and saving
        // an untouched form must not rewrite it as 5.
        priority: _priority == PriorityLevel.fromStored(task.priority)
            ? null
            : _priority.value,
        deadline:
            !_hasDeadline ||
                (task.deadline != null &&
                    deadline.isAtSameMomentAs(task.deadline!))
            ? null
            : deadline,
        clearDeadline: !_hasDeadline && task.deadline != null,
        description: notes == (task.description ?? '') ? null : notes,
      ),
    );
  }
}
