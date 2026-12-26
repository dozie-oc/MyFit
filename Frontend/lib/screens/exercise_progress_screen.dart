import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/models.dart';
import '../services/api_client.dart';
import '../theme.dart';
import '../widgets/line_chart.dart';

/// How the weights lifted in one exercise have changed over time.
class ExerciseProgressScreen extends StatefulWidget {
  final Exercise exercise;
  const ExerciseProgressScreen({super.key, required this.exercise});

  @override
  State<ExerciseProgressScreen> createState() => _ExerciseProgressScreenState();
}

class _ExerciseProgressScreenState extends State<ExerciseProgressScreen> {
  late Future<List<ExerciseProgress>> _future = _load();

  Future<List<ExerciseProgress>> _load() => ApiClient.getExerciseProgress(
        catalogId: widget.exercise.exerciseCatalogId,
        name: widget.exercise.name,
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.exercise.name)),
      body: FutureBuilder<List<ExerciseProgress>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const LoadingView();
          }
          if (snap.hasError) {
            return ErrorView(
              message: snap.error.toString(),
              onRetry: () => setState(() {
                _future = _load();
              }),
            );
          }
          final days = snap.requireData;
          if (days.isEmpty) {
            return const EmptyView(
              message: 'Log this exercise with a weight to see your progress.',
              icon: Icons.show_chart,
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: days.length < 2
                      ? const Text(
                          'Log this exercise on another day to see a chart.',
                          style: TextStyle(fontSize: 13))
                      : LineChart(
                          dates: [for (final d in days) d.date],
                          series: [
                            ChartSeries('Best weight', const Color(0xFF2563EB),
                                [for (final d in days) d.bestWeightKg]),
                            ChartSeries(
                                'Estimated max',
                                const Color(0xFFEB6834),
                                [for (final d in days) d.bestEst1rm]),
                          ],
                        ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 6, 4, 14),
                child: Text(
                  'Estimated max is the most you could probably lift once, '
                  'worked out from your weight and reps.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                ),
              ),
              Card(
                child: Column(
                  children: [
                    for (final d in days.reversed)
                      ListTile(
                        dense: true,
                        title: Text(DateFormat('EEE d MMM yyyy').format(d.date)),
                        subtitle: Text(
                            'Estimated max ${d.bestEst1rm.toStringAsFixed(1)} kg'),
                        trailing: Text('${d.bestWeightKg.toStringAsFixed(1)} kg',
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
