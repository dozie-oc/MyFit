import 'package:intl/intl.dart';

/// A workout: the exercises logged between starting and finishing it.
class WorkoutSession {
  /// Past this, a workout was never finished rather than still going.
  static const maxDuration = Duration(hours: 6);

  final int id;
  final String date;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final String status; // 'active', 'completed', 'abandoned'
  final String? notes;

  const WorkoutSession({
    required this.id,
    required this.date,
    this.startedAt,
    this.completedAt,
    this.status = 'active',
    this.notes,
  });

  factory WorkoutSession.fromJson(Map<String, dynamic> json) {
    DateTime? time(String key) =>
        DateTime.tryParse(json[key] as String? ?? '')?.toLocal();
    return WorkoutSession(
      id: (json['id'] as num).toInt(),
      date: json['date'] as String? ?? '',
      startedAt: time('started_at'),
      completedAt: time('completed_at'),
      status: json['status'] as String? ?? 'active',
      notes: json['notes'] as String?,
    );
  }

  /// When it started, or null if it was logged later for an earlier day.
  DateTime? get startTime {
    final started = startedAt;
    if (started == null) return null;
    return DateFormat('yyyy-MM-dd').format(started) == date ? started : null;
  }

  bool isInProgress(DateTime now) {
    final start = startTime;
    return status == 'active' &&
        start != null &&
        now.difference(start) < maxDuration;
  }

  /// How long it took, or null if that isn't known.
  Duration? get duration {
    final start = startTime, end = completedAt;
    if (start == null || end == null) return null;
    final length = end.difference(start);
    return length.isNegative || length > maxDuration ? null : length;
  }
}
