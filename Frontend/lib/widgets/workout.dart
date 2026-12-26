import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/models.dart';
import '../services/api_client.dart';

const _green = Color(0xFF10B981);
const _grey = Color(0xFF6B7280);

String _exercises(int count) => '$count exercise${count == 1 ? '' : 's'}';

/// The workout being done right now, with a running timer.
class WorkoutCard extends StatefulWidget {
  final WorkoutSession workout;
  final int exerciseCount;
  const WorkoutCard({
    super.key,
    required this.workout,
    required this.exerciseCount,
  });

  @override
  State<WorkoutCard> createState() => _WorkoutCardState();
}

class _WorkoutCardState extends State<WorkoutCard> {
  late final Timer _ticker;
  bool _cancelling = false;

  @override
  void initState() {
    super.initState();
    _ticker =
        Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _ticker.cancel();
    super.dispose();
  }

  String get _elapsed {
    final start = widget.workout.startTime ?? DateTime.now();
    final seconds = DateTime.now().difference(start).inSeconds;
    final time = Duration(seconds: seconds < 0 ? 0 : seconds);
    String two(int n) => n.toString().padLeft(2, '0');
    final minutes = time.inMinutes % 60;
    return time.inHours > 0
        ? '${time.inHours}:${two(minutes)}:${two(time.inSeconds % 60)}'
        : '$minutes:${two(time.inSeconds % 60)}';
  }

  Future<void> _cancel() async {
    setState(() => _cancelling = true);
    try {
      await ApiClient.updateWorkout(widget.workout.id, {'status': 'abandoned'});
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Couldn't cancel the workout: $e")));
    }
    if (mounted) setState(() => _cancelling = false);
  }

  void _openDialog({required bool finish}) => showDialog<void>(
        context: context,
        builder: (_) => _WorkoutDialog(workout: widget.workout, finish: finish),
      );

  @override
  Widget build(BuildContext context) {
    final notes = widget.workout.notes;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
        color: _green.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _green.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Workout in progress',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                Text('$_elapsed · ${_exercises(widget.exerciseCount)}',
                    style: const TextStyle(fontSize: 12, color: _grey)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Workout notes',
            icon: Icon(
              notes == null
                  ? Icons.note_add_outlined
                  : Icons.sticky_note_2_outlined,
              size: 20,
            ),
            onPressed: () => _openDialog(finish: false),
          ),
          // Nothing to keep yet, so there is nothing to finish.
          if (widget.exerciseCount == 0)
            TextButton(
              onPressed: _cancelling ? null : _cancel,
              child: const Text('Cancel'),
            )
          else
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _green,
                minimumSize: const Size(0, 36),
              ),
              onPressed: () => _openDialog(finish: true),
              child: const Text('Finish'),
            ),
        ],
      ),
    );
  }
}

/// Edits the workout's notes, and finishes it when [finish] is set.
class _WorkoutDialog extends StatefulWidget {
  final WorkoutSession workout;
  final bool finish;
  const _WorkoutDialog({required this.workout, required this.finish});

  @override
  State<_WorkoutDialog> createState() => _WorkoutDialogState();
}

class _WorkoutDialogState extends State<_WorkoutDialog> {
  late final _notes = TextEditingController(text: widget.workout.notes);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final notes = _notes.text.trim();
    try {
      await ApiClient.updateWorkout(widget.workout.id, {
        'notes': notes.isEmpty ? null : notes,
        if (widget.finish) 'status': 'completed',
      });
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.finish ? 'Finish workout?' : 'Workout notes'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _notes,
              autofocus: !widget.finish,
              maxLength: 500,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'Notes (optional)',
                hintText: 'How did it go?',
              ),
            ),
            if (_error != null)
              Text("Couldn't save: $_error",
                  style:
                      const TextStyle(color: Color(0xFFEF4444), fontSize: 13)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(widget.finish ? 'Keep going' : 'Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving
              ? 'Saving…'
              : _error != null
                  ? 'Try again'
                  : widget.finish
                      ? 'Finish'
                      : 'Save'),
        ),
      ],
    );
  }
}

/// Starts a workout. Shown when none is in progress.
class StartWorkoutButton extends StatefulWidget {
  const StartWorkoutButton({super.key});

  @override
  State<StartWorkoutButton> createState() => _StartWorkoutButtonState();
}

class _StartWorkoutButtonState extends State<StartWorkoutButton> {
  bool _starting = false;

  Future<void> _start() async {
    setState(() => _starting = true);
    try {
      await ApiClient.startWorkout(
          DateFormat('yyyy-MM-dd').format(DateTime.now()));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Couldn't start the workout: $e")));
    }
    if (mounted) setState(() => _starting = false);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: _starting ? null : _start,
          icon: const Icon(Icons.play_arrow_rounded, size: 18),
          label: const Text('Start workout'),
        ),
      ),
    );
  }
}

/// The exercises of one workout, or of one day where they have no workout.
class WorkoutGroup {
  final WorkoutSession? workout;
  final String date;
  final List<Exercise> exercises = [];
  WorkoutGroup(this.workout, this.date);

  /// Splits [exercises] into workouts, keeping the order they are in.
  static List<WorkoutGroup> from(
      List<Exercise> exercises, List<WorkoutSession> workouts) {
    final byId = {for (final w in workouts) w.id: w};
    final groups = <Object, WorkoutGroup>{};
    for (final e in exercises) {
      final workout = byId[e.workoutSessionId];
      groups
          .putIfAbsent(
              workout?.id ?? e.date, () => WorkoutGroup(workout, e.date))
          .exercises
          .add(e);
    }
    return groups.values.toList();
  }
}

/// When a workout was, how long it took and its notes.
class WorkoutHeader extends StatelessWidget {
  final WorkoutGroup group;
  const WorkoutHeader({super.key, required this.group});

  String _day(DateTime now) {
    final date = DateTime.tryParse(group.date);
    if (date == null) return group.date;
    final daysAgo = DateTime.utc(now.year, now.month, now.day)
        .difference(DateTime.utc(date.year, date.month, date.day))
        .inDays;
    if (daysAgo == 0) return 'Today';
    if (daysAgo == 1) return 'Yesterday';
    return DateFormat(date.year == now.year ? 'EEE d MMM' : 'EEE d MMM yyyy')
        .format(date);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final workout = group.workout;
    final start = workout?.startTime;
    final minutes = workout?.duration?.inMinutes ?? 0;
    final kcal =
        group.exercises.fold(0.0, (sum, e) => sum + e.caloriesBurned);
    final notes = workout?.notes;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [_day(now), if (start != null) DateFormat.Hm().format(start)]
                .join(', '),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          Text(
            [
              if (workout?.isInProgress(now) ?? false) 'In progress',
              if (workout?.status == 'abandoned') 'Cancelled',
              _exercises(group.exercises.length),
              if (minutes > 0) '$minutes min',
              '${kcal.toStringAsFixed(0)} kcal',
            ].join(' · '),
            style: const TextStyle(fontSize: 12, color: _grey),
          ),
          if (notes != null && notes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(notes,
                  style: const TextStyle(
                      fontSize: 12, fontStyle: FontStyle.italic)),
            ),
        ],
      ),
    );
  }
}
