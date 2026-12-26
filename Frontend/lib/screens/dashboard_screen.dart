
import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/api_client.dart';
import '../theme.dart';
import 'habits_screen.dart' show HabitActivityRing;
import 'recommendation_sheet.dart';
import '../main.dart' show TabActivatedNotifier;

// ─────────────────────────────────────────
// DASHBOARD / HOME SCREEN
// ─────────────────────────────────────────

class DashboardScreen extends StatefulWidget {
  final UserProfile user;
  final TabActivatedNotifier? tabNotifier;
  const DashboardScreen({super.key, required this.user, this.tabNotifier});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  DateTime _selectedDate = DateTime.now();
  late Future<_DashboardData> _future;

  @override
  void initState() {
    super.initState();
    _selectedDate = _stripTime(DateTime.now());
    _future = _load();
    ApiClient.addDataListener(_onDataChanged, {
      DataScope.meals,
      DataScope.exercises,
      DataScope.habits,
      DataScope.goal,
      DataScope.profile, // targets depend on the user's weight
    });
    widget.tabNotifier?.addListener(_onTabActivated);
  }

  @override
  void dispose() {
    ApiClient.removeDataListener(_onDataChanged);
    widget.tabNotifier?.removeListener(_onTabActivated);
    super.dispose();
  }

  void _onDataChanged() {
    if (mounted) {
      setState(() {
        _future = _load();
      });
    }
  }

  void _onTabActivated() {
    if (mounted) {
      setState(() {
        _selectedDate = _stripTime(DateTime.now());
        _future = _load();
      });
    }
  }

  DateTime _stripTime(DateTime d) => DateTime(d.year, d.month, d.day);

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<_DashboardData> _load() async {
    final dateStr = _fmtDate(_selectedDate);
    // Fetch 42 days of activity for the calendar (6 weeks back)
    final rangeStart = _selectedDate.subtract(const Duration(days: 41));
    final rangeEnd = _selectedDate.add(const Duration(days: 14));

    final results = await Future.wait([
      ApiClient.getSummary(dateStr).catchError((_) => const DailySummary.empty()),
      ApiClient.getMeals(dateStr),
      ApiClient.getExercises(dateStr),
      ApiClient.getHabits(),
      ApiClient.getHabitActivity(
        dateFrom: _fmtDate(rangeStart),
        dateTo: _fmtDate(rangeEnd),
      ),
      // Only fetch recommendation for today
      _isToday(_selectedDate)
          ? ApiClient.getTodayRecommendation()
              .catchError((_) => const Recommendation.none())
          : Future.value(const Recommendation.none()),
    ]);

    DailySummary summary = const DailySummary.empty();
    if (results[0] is DailySummary) {
      summary = results[0] as DailySummary;
    }

    final recommendation = results[5] as Recommendation;

    return _DashboardData(
      summary: summary,
      meals: results[1] as List<Meal>,
      exercises: results[2] as List<Exercise>,
      habits: results[3] as List<Habit>,
      activity: results[4] as List<HabitActivityDay>,
      recommendation: recommendation,
    );
  }

  bool _isToday(DateTime d) {
    final now = DateTime.now();
    return d.year == now.year && d.month == now.month && d.day == now.day;
  }

  Future<void> _handleRefresh() async {
    setState(() {
      _future = _load();
    });
    try {
      await _future;
    } catch (_) {
      // The FutureBuilder shows the error.
    }
  }

  void _selectDate(DateTime d) {
    final newDate = _stripTime(d);
    if (newDate == _selectedDate) return;
    setState(() {
      _selectedDate = newDate;
      _future = _load();
    });
  }

  String _greeting() {
    final h = DateTime.now().hour;
    final name = widget.user.username.isNotEmpty ? widget.user.username : 'User';
    if (h >= 5 && h < 12) return 'Good morning, $name';
    if (h >= 12 && h < 17) return 'Good afternoon, $name';
    if (h >= 17 && h < 21) return 'Good evening, $name';
    return 'Hey, $name';
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_DashboardData>(
      future: _future,
      builder: (context, snap) {
        final data = snap.data;
        final loading =
            snap.connectionState == ConnectionState.waiting && data == null;

        // Show FAB when user has logged something today and viewing today
        final hasActivity = data != null &&
            _isToday(_selectedDate) &&
            (data.meals.isNotEmpty || data.exercises.isNotEmpty);

        return Scaffold(
          backgroundColor: const Color(0xFFF8F9FA),
          floatingActionButton: hasActivity
              ? const RecommendationFAB()
              : null,
          body: RefreshIndicator(
            onRefresh: _handleRefresh,
            // Drop the spinner just below the pinned app bar.
            edgeOffset: MediaQuery.paddingOf(context).top +
                kToolbarHeight +
                _CalendarStrip.height,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                // ── App bar + calendar strip ─────────────
                SliverAppBar(
                  backgroundColor: Colors.white,
                  surfaceTintColor: Colors.transparent,
                  pinned: true,
                  elevation: 0,
                  centerTitle: false,
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _greeting(),
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF111827)),
                      ),
                      Text(
                        _humanDate(_selectedDate),
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF9CA3AF)),
                      ),
                    ],
                  ),
                  actions: [
                    IconButton(
                      icon: const Icon(Icons.refresh_outlined, size: 20),
                      tooltip: 'Refresh',
                      onPressed: _handleRefresh,
                      color: const Color(0xFF9CA3AF),
                    ),
                  ],
                  bottom: PreferredSize(
                    preferredSize: const Size.fromHeight(_CalendarStrip.height),
                    child: _CalendarStrip(
                      selectedDate: _selectedDate,
                      habits: data?.habits ?? [],
                      activityByDate: _buildActivityMap(data?.activity ?? []),
                      onSelectDate: _selectDate,
                      onExpand: () => _openFullCalendar(data),
                    ),
                  ),
                ),

                // ── Content ──────────────────────────────
                SliverToBoxAdapter(
                  child: loading
                      ? const Padding(
                          padding: EdgeInsets.only(top: 80),
                          child: LoadingView())
                      : snap.hasError
                          ? ErrorView(
                              message: snap.error.toString(),
                              onRetry: _handleRefresh)
                          : _DashboardContent(
                              data: data!,
                              selectedDate: _selectedDate,
                            ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Map<String, HabitActivityDay> _buildActivityMap(
      List<HabitActivityDay> activity) {
    final m = <String, HabitActivityDay>{};
    for (final a in activity) {
      if (a.date.isNotEmpty) m[a.date] = a;
    }
    return m;
  }

  void _openFullCalendar(_DashboardData? data) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _FullCalendarModal(
        selectedDate: _selectedDate,
        habits: data?.habits ?? [],
        activityByDate: _buildActivityMap(data?.activity ?? []),
        onSelectDate: (d) {
          Navigator.pop(context);
          _selectDate(d);
        },
      ),
    );
  }

  String _humanDate(DateTime d) {
    const months = [
      '', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    const weekdays = [
      '', 'Monday', 'Tuesday', 'Wednesday', 'Thursday',
      'Friday', 'Saturday', 'Sunday'
    ];
    return '${weekdays[d.weekday]}, ${d.day} ${months[d.month]} ${d.year}';
  }
}

// ─────────────────────────────────────────
// DATA HOLDER
// ─────────────────────────────────────────

class _DashboardData {
  final DailySummary summary;
  final List<Meal> meals;
  final List<Exercise> exercises;
  final List<Habit> habits;
  final List<HabitActivityDay> activity;
  final Recommendation recommendation;
  const _DashboardData({
    required this.summary,
    required this.meals,
    required this.exercises,
    required this.habits,
    required this.activity,
    this.recommendation = const Recommendation.none(),
  });
}

// ─────────────────────────────────────────
// CALENDAR STRIP (7-day scrollable)
// ─────────────────────────────────────────

class _CalendarStrip extends StatefulWidget {
  /// Divider (1) + day cells (84) + bottom padding (8).
  static const height = 93.0;

  final DateTime selectedDate;
  final List<Habit> habits;
  final Map<String, HabitActivityDay> activityByDate;
  final void Function(DateTime) onSelectDate;
  final VoidCallback onExpand;

  const _CalendarStrip({
    required this.selectedDate,
    required this.habits,
    required this.activityByDate,
    required this.onSelectDate,
    required this.onExpand,
  });

  @override
  State<_CalendarStrip> createState() => _CalendarStripState();
}

class _CalendarStripState extends State<_CalendarStrip> {
  late final ScrollController _scrollCtrl;
  static const double _cellW = 52.0;

  DateTime _stripAnchor = DateTime.now(); // Monday of shown week

  @override
  void initState() {
    super.initState();
    _scrollCtrl = ScrollController();
    _stripAnchor = _mondayOf(DateTime.now());

    // After first frame, scroll so today is visible
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToSelected();
    });
  }

  @override
  void didUpdateWidget(_CalendarStrip old) {
    super.didUpdateWidget(old);
    if (old.selectedDate != widget.selectedDate) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToSelected();
      });
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  // Midnight, so strip dates compare equal to the (time-stripped) selected date.
  DateTime _mondayOf(DateTime d) =>
      DateTime(d.year, d.month, d.day - (d.weekday - 1));

  void _scrollToSelected() {
    if (!_scrollCtrl.hasClients) return;
    final start = _stripAnchor.subtract(const Duration(days: 14));
    final dayIndex = widget.selectedDate.difference(start).inDays;
    final viewportW = _scrollCtrl.position.viewportDimension;
    // Center the selected date cell in the viewport
    final targetOffset = (dayIndex * _cellW) + (_cellW / 2) - (viewportW / 2);
    _scrollCtrl.animateTo(
      targetOffset.clamp(0.0, _scrollCtrl.position.maxScrollExtent),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Show 42 days: 3 weeks back to 3 weeks forward
    final start = _stripAnchor.subtract(const Duration(days: 14));
    final totalDays = 56;

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        children: [
          const Divider(height: 1),
          SizedBox(
            height: 84,
            child: Row(
              children: [
                // Scroll area
                Expanded(
                  child: ListView.builder(
                    controller: _scrollCtrl,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 4),
                    itemCount: totalDays,
                    itemBuilder: (_, i) {
                      final d =
                          DateTime(start.year, start.month, start.day + i);
                      return _StripCell(
                        date: d,
                        isSelected: d == widget.selectedDate,
                        habits: widget.habits,
                        activity: widget.activityByDate[
                            _fmtDate(d)],
                        onTap: () => widget.onSelectDate(d),
                      );
                    },
                  ),
                ),
                // Expand button
                GestureDetector(
                  onTap: widget.onExpand,
                  child: Container(
                    width: 36,
                    height: double.infinity,
                    color: Colors.white,
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.expand_less_rounded,
                            size: 18, color: Color(0xFF9CA3AF)),
                        Icon(Icons.calendar_month_outlined,
                            size: 14, color: Color(0xFFD1D5DB)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

class _StripCell extends StatelessWidget {
  final DateTime date;
  final bool isSelected;
  final List<Habit> habits;
  final HabitActivityDay? activity;
  final VoidCallback onTap;

  const _StripCell({
    required this.date,
    required this.isSelected,
    required this.habits,
    required this.activity,
    required this.onTap,
  });

  static const _dayLabels = ['', 'M', 'T', 'W', 'T', 'F', 'S', 'S'];

  @override
  Widget build(BuildContext context) {
    final isToday = _fmtDate(date) == _fmtDate(DateTime.now());
    final completed = activity?.completedHabitIds ?? [];
    final pending = activity?.pendingHabitIds ?? [];

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 48,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: isSelected
              ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.08)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: isToday
              ? Border.all(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.4),
                  width: 1.5)
              : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _dayLabels[date.weekday],
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w500,
                height: 1.1,
                color: isSelected
                    ? Theme.of(context).colorScheme.primary
                    : const Color(0xFF9CA3AF),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              date.day.toString(),
              style: TextStyle(
                fontSize: 15,
                fontWeight: isToday || isSelected
                    ? FontWeight.w700
                    : FontWeight.w500,
                height: 1.1,
                color: isSelected
                    ? Theme.of(context).colorScheme.primary
                    : isToday
                        ? const Color(0xFF111827)
                        : const Color(0xFF6B7280),
              ),
            ),
            const SizedBox(height: 4),
            // Activity ring
            HabitActivityRing(
              habits: habits,
              completedIds: completed,
              pendingIds: pending,
              size: 20,
              strokeWidth: 3.5,
            ),
          ],
        ),
      ),
    );
  }

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

// ─────────────────────────────────────────
// FULL CALENDAR MODAL
// ─────────────────────────────────────────

class _FullCalendarModal extends StatefulWidget {
  final DateTime selectedDate;
  final List<Habit> habits;
  final Map<String, HabitActivityDay> activityByDate;
  final void Function(DateTime) onSelectDate;

  const _FullCalendarModal({
    required this.selectedDate,
    required this.habits,
    required this.activityByDate,
    required this.onSelectDate,
  });

  @override
  State<_FullCalendarModal> createState() => _FullCalendarModalState();
}

class _FullCalendarModalState extends State<_FullCalendarModal> {
  late PageController _pageCtrl;
  late DateTime _focusedMonth;
  late DateTime _selected;

  // Full activity fetch for all months
  Map<String, HabitActivityDay> _fullActivity = {};

  @override
  void initState() {
    super.initState();
    _selected = widget.selectedDate;
    _focusedMonth =
        DateTime(widget.selectedDate.year, widget.selectedDate.month);
    _fullActivity = Map.from(widget.activityByDate);

    // Start at a page that puts today's month at index 6 (6 months back as page 0)
    _pageCtrl = PageController(initialPage: 6);
    _fetchFullRange();
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchFullRange() async {
    try {
      final now = DateTime.now();
      final from = DateTime(now.year - 1, now.month);
      final to = DateTime(now.year + 1, now.month + 1, 0);
      final result = await ApiClient.getHabitActivity(
        dateFrom: _fmtDate(from),
        dateTo: _fmtDate(to),
      );
      final map = <String, HabitActivityDay>{};
      for (final a in result) {
        if (a.date.isNotEmpty) map[a.date] = a;
      }
      if (mounted) setState(() => _fullActivity = map);
    } catch (_) {}
  }

  DateTime _monthAtPage(int page) {
    final now = DateTime.now();
    final baseMonth = DateTime(now.year, now.month);
    return DateTime(baseMonth.year, baseMonth.month + (page - 6));
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.5,
      builder: (_, ctrl) => Column(
        children: [
          // Handle
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Container(
              width: 40, height: 4,
              decoration: BoxDecoration(
                  color: const Color(0xFFD1D5DB),
                  borderRadius: BorderRadius.circular(2)),
            ),
          ),

          // Month title + nav
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () => _pageCtrl.previousPage(
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOut),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      _monthLabel(_focusedMonth),
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  onPressed: () => _pageCtrl.nextPage(
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOut),
                ),
              ],
            ),
          ),

          // Day-of-week headers
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: const ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su']
                  .map((d) => SizedBox(
                        width: 40,
                        child: Center(
                          child: Text(d,
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: Color(0xFF9CA3AF))),
                        ),
                      ))
                  .toList(),
            ),
          ),
          const SizedBox(height: 4),

          // Page view of months
          Expanded(
            child: PageView.builder(
              controller: _pageCtrl,
              onPageChanged: (p) =>
                  setState(() => _focusedMonth = _monthAtPage(p)),
              itemBuilder: (_, page) {
                final month = _monthAtPage(page);
                return _MonthGrid(
                  month: month,
                  selectedDate: _selected,
                  habits: widget.habits,
                  activityByDate: _fullActivity,
                  onSelectDate: (d) {
                    setState(() => _selected = d);
                    widget.onSelectDate(d);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _monthLabel(DateTime d) {
    const months = [
      '', 'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];
    return '${months[d.month]} ${d.year}';
  }

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

class _MonthGrid extends StatelessWidget {
  final DateTime month;
  final DateTime selectedDate;
  final List<Habit> habits;
  final Map<String, HabitActivityDay> activityByDate;
  final void Function(DateTime) onSelectDate;

  const _MonthGrid({
    required this.month,
    required this.selectedDate,
    required this.habits,
    required this.activityByDate,
    required this.onSelectDate,
  });

  @override
  Widget build(BuildContext context) {
    // First day of month, aligned to Monday
    final firstOfMonth = DateTime(month.year, month.month, 1);
    final gridStart =
        firstOfMonth.subtract(Duration(days: firstOfMonth.weekday - 1));

    // Number of rows needed
    final lastOfMonth = DateTime(month.year, month.month + 1, 0);
    final totalDays =
        lastOfMonth.day + (firstOfMonth.weekday - 1) +
            (7 - lastOfMonth.weekday) % 7;
    final rows = totalDays ~/ 7;

    final today = DateTime.now();
    final todayStripped = DateTime(today.year, today.month, today.day);

    // Fixed row height: 28px date circle + 3px gap + 18px ring = 49px + vertical padding
    const double rowHeight = 52.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        children: List.generate(rows, (row) {
          return SizedBox(
            height: rowHeight,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: List.generate(7, (col) {
                final d = gridStart.add(Duration(days: row * 7 + col));
                final isCurrentMonth = d.month == month.month;
                final isToday = d == todayStripped;
                final isSelected = d == selectedDate;
                final ds = _fmtDate(d);
                final activity = activityByDate[ds];
                final completed = activity?.completedHabitIds ?? [];
                final pending = activity?.pendingHabitIds ?? [];

                return GestureDetector(
                  onTap: () => onSelectDate(d),
                  child: SizedBox(
                    width: 40,
                    height: rowHeight,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Date number
                        Container(
                          width: 28, height: 28,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isSelected
                                ? Theme.of(context).colorScheme.primary
                                : isToday
                                    ? Theme.of(context)
                                        .colorScheme
                                        .primary
                                        .withValues(alpha: 0.12)
                                    : Colors.transparent,
                          ),
                          child: Center(
                            child: Text(
                              d.day.toString(),
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isToday || isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                                color: isSelected
                                    ? Colors.white
                                    : isCurrentMonth
                                        ? const Color(0xFF111827)
                                        : const Color(0xFFD1D5DB),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 3),
                        // Habit ring
                        if (isCurrentMonth &&
                            (completed.isNotEmpty || pending.isNotEmpty))
                          HabitActivityRing(
                            habits: habits,
                            completedIds: completed,
                            pendingIds: pending,
                            size: 18,
                            strokeWidth: 3,
                          )
                        else
                          const SizedBox(height: 18),
                      ],
                    ),
                  ),
                );
              }),
            ),
          );
        }),
      ),
    );
  }

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

// ─────────────────────────────────────────
// DASHBOARD CONTENT
// ─────────────────────────────────────────

class _DashboardContent extends StatelessWidget {
  final _DashboardData data;
  final DateTime selectedDate;
  const _DashboardContent(
      {required this.data, required this.selectedDate});

  bool get _isToday {
    final now = DateTime.now();
    return selectedDate.year == now.year &&
        selectedDate.month == now.month &&
        selectedDate.day == now.day;
  }

  @override
  Widget build(BuildContext context) {
    final s = data.summary;
    final caloriesIn = s.caloriesInDouble;
    final caloriesOut = s.caloriesOutDouble;
    final net = caloriesIn - caloriesOut;

    final totalProtein = data.meals.fold<double>(
        0, (acc, m) => acc + m.protein);
    final totalCarbs = data.meals.fold<double>(
        0, (acc, m) => acc + m.carbs);
    final totalFat = data.meals.fold<double>(
        0, (acc, m) => acc + m.fat);

    final isToday = _isToday;
    final nothingLoggedToday = isToday &&
        data.meals.isEmpty &&
        data.exercises.isEmpty;
    final rec = data.recommendation;
    final hasRec = rec.hasRecommendation;

    return Column(
      children: [
        // ── Calorie summary card ───────────────────
        const SectionHeader(title: "DAILY SUMMARY"),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _SummaryStat(
                          label: 'In',
                          value: caloriesIn.toStringAsFixed(0),
                          unit: 'kcal',
                          color: const Color(0xFF2563EB)),
                      _SummaryStat(
                          label: 'Burned',
                          value: caloriesOut.toStringAsFixed(0),
                          unit: 'kcal',
                          color: const Color(0xFFEF4444)),
                      _SummaryStat(
                          label: 'Net',
                          value: net.toStringAsFixed(0),
                          unit: 'kcal',
                          color: net <= 0
                              ? const Color(0xFF10B981)
                              : const Color(0xFFF59E0B)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (s.calorieTarget != null && s.proteinTarget != null) ...[
                    _TargetProgress(
                      label: 'Calories',
                      value: caloriesIn,
                      target: s.calorieTarget!,
                      unit: 'kcal',
                      color: const Color(0xFF2563EB),
                      overColor: const Color(0xFFF59E0B),
                    ),
                    const SizedBox(height: 12),
                    _TargetProgress(
                      label: 'Protein',
                      value: totalProtein,
                      target: s.proteinTarget!,
                      unit: 'g',
                      color: const Color(0xFF10B981),
                    ),
                    const SizedBox(height: 16),
                  ] else if (s.date.isNotEmpty) ...[
                    // An empty date means the summary itself failed to load.
                    const Text(
                      'Add your weight in Profile to see your daily targets.',
                      style: TextStyle(
                          fontSize: 12, color: Color(0xFF6B7280)),
                    ),
                    const SizedBox(height: 16),
                  ],
                  NutrientRow(
                    calories: caloriesIn,
                    protein: totalProtein,
                    carbs: totalCarbs,
                    fat: totalFat,
                  ),
                ],
              ),
            ),
          ),
        ),

        // ── Recommendation card (shown when nothing logged today) ──
        if (nothingLoggedToday && hasRec)
          _RecommendationCard(recommendation: rec),

        // ── Meals ─────────────────────────────────
        SectionHeader(
          title: 'MEALS',
          trailing: Text('${data.meals.length} logged',
              style: const TextStyle(
                  fontSize: 12, color: Color(0xFF9CA3AF))),
        ),
        if (data.meals.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                    isToday
                        ? 'No meals logged today.'
                        : 'No meals on this day.',
                    style: const TextStyle(color: Color(0xFF9CA3AF))),
              ),
            ),
          )
        else
          ...data.meals.map((m) => _MealTile(meal: m)),

        // ── Exercises ─────────────────────────────
        SectionHeader(
          title: 'EXERCISES',
          trailing: Text('${data.exercises.length} logged',
              style: const TextStyle(
                  fontSize: 12, color: Color(0xFF9CA3AF))),
        ),
        if (data.exercises.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                    isToday
                        ? 'No exercises logged today.'
                        : 'No exercises on this day.',
                    style: const TextStyle(color: Color(0xFF9CA3AF))),
              ),
            ),
          )
        else
          ...data.exercises.map((e) => _ExerciseTile(exercise: e)),

        const SizedBox(height: 80),
      ],
    );
  }
}

// ─────────────────────────────────────────
// RECOMMENDATION CARD (shown when no data logged)
// ─────────────────────────────────────────

class _RecommendationCard extends StatelessWidget {
  final Recommendation recommendation;
  const _RecommendationCard({required this.recommendation});

  @override
  Widget build(BuildContext context) {
    final type = recommendation.type;
    final title = recommendation.title.isEmpty
        ? 'Today\'s recommendation'
        : recommendation.title;
    final reason = recommendation.reason;

    final isExercise = type == 'exercise';
    final accentColor = isExercise
        ? const Color(0xFF10B981)
        : const Color(0xFF2563EB);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showRecommendationSheet(context),
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: accentColor, width: 4),
              ),
            ),
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.auto_awesome_rounded,
                    size: 20,
                    color: accentColor,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(
                        reason,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF6B7280)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.chevron_right_rounded,
                    size: 18, color: accentColor),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────
// STAT / TILE WIDGETS
// ─────────────────────────────────────────

class _SummaryStat extends StatelessWidget {
  final String label;
  final String value;
  final String unit;
  final Color color;
  const _SummaryStat(
      {required this.label,
      required this.value,
      required this.unit,
      required this.color});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(value,
            style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: color)),
        Text(unit,
            style: const TextStyle(
                fontSize: 11, color: Color(0xFF9CA3AF))),
        Text(label,
            style: const TextStyle(
                fontSize: 12, color: Color(0xFF6B7280))),
      ],
    );
  }
}

/// Progress towards a daily target, e.g. "1450 of 2100 kcal" / "650 kcal left".
class _TargetProgress extends StatelessWidget {
  final String label;
  final double value;
  final int target;
  final String unit;
  final Color color;

  /// Set when going over matters; otherwise passing the target is a success.
  final Color? overColor;

  const _TargetProgress({
    required this.label,
    required this.value,
    required this.target,
    required this.unit,
    required this.color,
    this.overColor,
  });

  @override
  Widget build(BuildContext context) {
    final left = target - value.round();
    final isOver = left < 0 && overColor != null;
    final barColor = isOver ? overColor! : color;
    final status = left > 0
        ? '$left $unit left'
        : isOver
            ? '${-left} $unit over'
            : 'Target reached';

    return Column(
      children: [
        Row(
          children: [
            Text(label,
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(width: 8),
            Expanded(
              child: Text('${value.round()} of $target $unit',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12, color: Color(0xFF6B7280))),
            ),
            Text(status,
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600)),
          ],
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: (value / target).clamp(0.0, 1.0),
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
          color: barColor,
          backgroundColor: barColor.withValues(alpha: 0.15),
        ),
      ],
    );
  }
}

class _MealTile extends StatelessWidget {
  final Meal meal;
  const _MealTile({required this.meal});

  @override
  Widget build(BuildContext context) {
    final cal = meal.calories;
    final items = meal.items;

    String itemSummary = '';
    if (items.isNotEmpty) {
      final names = items.map((it) {
        final name = it.foodName;
        final gram =
            it.gramWeight > 0 ? it.gramWeight.toStringAsFixed(0) : '';
        return name.isNotEmpty
            ? (gram.isNotEmpty ? '$name (${gram}g)' : name)
            : 'Food #${it.foodId}';
      }).toList();
      itemSummary = names.join(', ');
    } else {
      itemSummary = 'No food items';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: 16, vertical: 12),
          child: Row(
            children: [
              const Icon(Icons.restaurant_outlined,
                  size: 18, color: Color(0xFF9CA3AF)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      itemSummary,
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                        '${items.length} item${items.length == 1 ? '' : 's'}',
                        style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF9CA3AF))),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text('${cal.toStringAsFixed(0)} kcal',
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF2563EB))),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExerciseTile extends StatelessWidget {
  final Exercise exercise;
  const _ExerciseTile({required this.exercise});

  @override
  Widget build(BuildContext context) {
    final name = exercise.name;
    final category = exercise.category;
    final cal = exercise.caloriesBurned;
    final mins = exercise.durationMinutes;
    final reps = exercise.reps;
    final sets = exercise.sets;
    final weight = exercise.weightKg;
    final dist = exercise.distanceKm;
    final intensity = exercise.intensity;

    IconData iconData = Icons.fitness_center;
    if (category == 'cardio') {
      iconData = Icons.directions_run;
    } else if (category == 'flexibility') {
      iconData = Icons.self_improvement;
    }

    final details = <String>[];
    if (sets != null && reps != null) {
      details.add('$sets sets × $reps reps');
      if (weight != null && weight > 0) details.add('@ ${weight}kg');
    } else if (reps != null) {
      details.add('$reps reps');
    }
    if (mins != null) details.add('$mins min');
    if (dist != null && dist > 0) details.add('${dist}km');
    if (intensity != null &&
        intensity.isNotEmpty &&
        intensity != 'moderate') {
      details.add(intensity);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(iconData,
                  size: 18, color: const Color(0xFF9CA3AF)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500)),
                    if (details.isNotEmpty)
                      Text(
                        details.join(' · '),
                        style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF9CA3AF)),
                      ),
                  ],
                ),
              ),
              Text('${cal.toStringAsFixed(0)} kcal',
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFEF4444))),
            ],
          ),
        ),
      ),
    );
  }
}
