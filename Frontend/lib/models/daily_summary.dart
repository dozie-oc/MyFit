class DailySummary {
  final String date;
  final int caloriesIn;
  final int caloriesOut;
  final int netCalories;

  /// Daily targets; null until the user's weight is known.
  final int? calorieTarget;
  final int? proteinTarget;

  const DailySummary({
    required this.date,
    required this.caloriesIn,
    required this.caloriesOut,
    required this.netCalories,
    this.calorieTarget,
    this.proteinTarget,
  });

  const DailySummary.empty([String defaultDate = ''])
      : date = defaultDate,
        caloriesIn = 0,
        caloriesOut = 0,
        netCalories = 0,
        calorieTarget = null,
        proteinTarget = null;

  double get caloriesInDouble => caloriesIn.toDouble();
  double get caloriesOutDouble => caloriesOut.toDouble();
  double get netCaloriesDouble => netCalories.toDouble();

  factory DailySummary.fromJson(Map<String, dynamic> json) {
    final calIn = (json['calories_in'] as num?)?.round() ?? 0;
    final calOut = (json['calories_out'] as num?)?.round() ?? 0;
    final net = (json['net_calories'] as num?)?.round() ?? (calIn - calOut);

    return DailySummary(
      date: json['date'] as String? ?? '',
      caloriesIn: calIn,
      caloriesOut: calOut,
      netCalories: net,
      calorieTarget: (json['calorie_target'] as num?)?.round(),
      proteinTarget: (json['protein_target'] as num?)?.round(),
    );
  }
}
