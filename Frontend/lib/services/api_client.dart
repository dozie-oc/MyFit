import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import '../models/models.dart';

// ─────────────────────────────────────────
// CONFIG
// ─────────────────────────────────────────

const bool kEnableDevAdmin =
    bool.fromEnvironment('ENABLE_DEV_ADMIN', defaultValue: true);

const String _customBaseUrlKey = 'custom_api_base_url';
String? _customBaseUrl;

String get kDefaultBaseUrl {
  const override = String.fromEnvironment('API_BASE_URL');
  if (override.isNotEmpty) return override;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return 'http://10.0.2.2:8000';
  }
  return 'http://127.0.0.1:8000';
}

String get kBaseUrl {
  if (_customBaseUrl != null && _customBaseUrl!.isNotEmpty) {
    return _customBaseUrl!;
  }
  return kDefaultBaseUrl;
}

// ─────────────────────────────────────────
// EXCEPTIONS
// ─────────────────────────────────────────

class ApiException implements Exception {
  final int statusCode;
  final String message;
  const ApiException(this.statusCode, this.message);
  @override
  String toString() => message;
}

// ─────────────────────────────────────────
// HTTP CLIENT HELPER & EVENT BUS
// ─────────────────────────────────────────

/// Categories of data a mutation can change. Screens subscribe only to
/// the scopes they actually display so unrelated tabs (all kept alive by
/// the IndexedStack) do not refetch on every change.
enum DataScope { meals, exercises, habits, foods, profile, goal }

class ApiClient {
  static const _tokenKey = 'auth_token';

  // ── Scoped, debounced change notifications ──────────────────────

  static final Map<VoidCallback, Set<DataScope>> _dataListeners = {};
  static final Set<DataScope> _pendingScopes = {};
  static Timer? _debounce;

  /// Subscribe [listener] to changes in any of [scopes].
  static void addDataListener(VoidCallback listener, Set<DataScope> scopes) {
    _dataListeners[listener] = scopes;
  }

  static void removeDataListener(VoidCallback listener) {
    _dataListeners.remove(listener);
  }

  /// Announce that data in [scopes] changed. Rapid successive calls are
  /// coalesced into a single notification per interested listener.
  static void notifyDataChanged(Set<DataScope> scopes) {
    _pendingScopes.addAll(scopes);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 150), () {
      final changed = Set<DataScope>.of(_pendingScopes);
      _pendingScopes.clear();
      for (final entry in List.of(_dataListeners.entries)) {
        if (entry.value.any(changed.contains)) entry.key();
      }
    });
  }

  // ── Base URL & Server Configuration ──────────────────────

  static Future<void> initBaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    _customBaseUrl = prefs.getString(_customBaseUrlKey);
  }

  static String getBaseUrl() => kBaseUrl;

  static String getDefaultBaseUrl() => kDefaultBaseUrl;

  static bool get hasCustomBaseUrl =>
      _customBaseUrl != null && _customBaseUrl!.isNotEmpty;

  static Future<void> setCustomBaseUrl(String? url) async {
    final prefs = await SharedPreferences.getInstance();
    var clean = url?.trim() ?? '';
    clean = clean.replaceAll(RegExp(r'/+$'), '');
    if (clean.isEmpty) {
      _customBaseUrl = null;
      await prefs.remove(_customBaseUrlKey);
    } else {
      if (!clean.startsWith('http://') && !clean.startsWith('https://')) {
        clean = 'http://$clean';
      }
      _customBaseUrl = clean;
      await prefs.setString(_customBaseUrlKey, clean);
    }
  }

  /// Pings the backend root endpoint '/' to verify connectivity.
  static Future<({bool ok, String message})> testConnection([String? testUrl]) async {
    String target = testUrl?.trim() ?? kBaseUrl;
    target = target.replaceAll(RegExp(r'/+$'), '');
    if (target.isEmpty) {
      return (ok: false, message: 'Server URL cannot be empty');
    }
    if (!target.startsWith('http://') && !target.startsWith('https://')) {
      target = 'http://$target';
    }
    try {
      final uri = Uri.parse('$target/');
      final res = await http.get(uri).timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        return (ok: true, message: 'Connected to server successfully (200 OK)');
      }
      return (ok: false, message: 'Server responded with HTTP ${res.statusCode}');
    } catch (e) {
      return (ok: false, message: '$e');
    }
  }

  // ── Token storage ──────────────────────

  static Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_tokenKey);
  }

  static Future<void> saveToken(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token);
  }

  static Future<void> clearToken() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
  }

  // ── Auth headers ──────────────────────

  static Future<Map<String, String>> _authHeaders() async {
    final token = await getToken();
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  static Uri _uri(String path, [Map<String, String>? params]) {
    final uri = Uri.parse('$kBaseUrl$path');
    if (params != null && params.isNotEmpty) {
      return uri.replace(queryParameters: params);
    }
    return uri;
  }

  /// Invoked on a 401 from any non-login/register call.
  static void Function()? onUnauthorized;

  static const Duration _timeout = Duration(seconds: 15);

  static dynamic _decode(http.Response res, [String path = '']) {
    if (res.statusCode == 401 &&
        path != '/auth/login' &&
        path != '/auth/register' &&
        path != '/auth/admin-login') {
      onUnauthorized?.call();
    }
    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (res.body.isEmpty) return null;
      return jsonDecode(res.body);
    }
    String message = 'Request failed (${res.statusCode})';
    try {
      final body = jsonDecode(res.body);
      final detail = body['detail'];
      if (detail is List && detail.isNotEmpty) {
        message = detail.map((e) {
          if (e is Map) {
            final loc = (e['loc'] as List?)?.join('.') ?? '';
            final msg = e['msg'] ?? '';
            return loc.isNotEmpty ? '$loc: $msg' : msg.toString();
          }
          return e.toString();
        }).join('\n');
      } else if (detail != null) {
        message = detail.toString();
      }
    } catch (_) {
      if (res.body.isNotEmpty) {
        message = res.body;
      }
    }
    throw ApiException(res.statusCode, message);
  }

  // ── CRUD helpers ──────────────────────

  /// Turns "server unreachable" and timeouts into [ApiException], which every
  /// screen already knows how to show.
  static Future<http.Response> _send(Future<http.Response> request) async {
    try {
      return await request.timeout(_timeout);
    } on TimeoutException {
      throw const ApiException(0, 'The server took too long to respond.');
    } on http.ClientException {
      throw const ApiException(0, "Can't reach the server. Check your connection.");
    }
  }

  static Future<dynamic> get(String path,
      [Map<String, String>? params]) async {
    final res = await _send(http
        .get(_uri(path, params), headers: await _authHeaders()));
    return _decode(res, path);
  }

  static Future<dynamic> post(String path, Map<String, dynamic> body) async {
    final res = await _send(http
        .post(_uri(path),
            headers: await _authHeaders(), body: jsonEncode(body)));
    return _decode(res, path);
  }

  static Future<dynamic> patch(String path, Map<String, dynamic> body) async {
    final res = await _send(http
        .patch(_uri(path),
            headers: await _authHeaders(), body: jsonEncode(body)));
    return _decode(res, path);
  }

  static Future<dynamic> put(String path, Map<String, dynamic> body) async {
    final res = await _send(http
        .put(_uri(path),
            headers: await _authHeaders(), body: jsonEncode(body)));
    return _decode(res, path);
  }

  static Future<void> delete(String path) async {
    final res = await _send(http
        .delete(_uri(path), headers: await _authHeaders()));
    _decode(res, path);
  }

  /// Maps a decoded JSON list to typed models. Throws if [res] is not a list.
  static List<T> _list<T>(
      dynamic res, T Function(Map<String, dynamic>) fromJson) {
    if (res is! List) {
      throw ApiException(0, 'Unexpected response: expected a list');
    }
    return res.map((e) => fromJson(e as Map<String, dynamic>)).toList();
  }

  // ─────────────────────────────────────
  // AUTH & MEASUREMENTS
  // ─────────────────────────────────────

  static Future<Map<String, dynamic>> register({
    required String username,
    required String password,
    double? weight,
    double? height,
    String? birthdate,
  }) async {
    final body = <String, dynamic>{
      'username': username,
      'password': password,
      if (weight != null) 'weight': weight,
      if (height != null) 'height': height,
      if (birthdate != null) 'birthdate': birthdate,
    };
    return await post('/auth/register', body);
  }

  static Future<String> login(String username, String password) async {
    final data = await post('/auth/login', {
      'username': username,
      'password': password,
    });
    final token = data['access_token'] as String;
    await saveToken(token);
    return token;
  }

  static Future<String> adminLogin() async {
    final data = await post('/auth/admin-login', {});
    final token = data['access_token'] as String;
    await saveToken(token);
    return token;
  }

  static Future<UserProfile> me() async {
    final res = await get('/auth/me');
    return UserProfile.fromJson(res as Map<String, dynamic>);
  }

  static Future<Map<String, dynamic>> updateMeasurements({
    double? weight,
    double? height,
    String? birthdate,
  }) async {
    final body = <String, dynamic>{
      if (weight != null) 'weight': weight,
      if (height != null) 'height': height,
      if (birthdate != null) 'birthdate': birthdate,
    };
    final data = await patch('/auth/measurements', body);
    notifyDataChanged({DataScope.profile, DataScope.goal});
    return data;
  }

  // ─────────────────────────────────────
  // FOODS
  // ─────────────────────────────────────

  static Future<List<FoodItem>> getFoods([String? query]) async {
    final params = <String, String>{};
    final hasQuery = query?.trim().isNotEmpty == true;
    if (hasQuery) params['q'] = query!.trim();
    final res = await get('/foods${hasQuery ? '/search' : ''}', params);
    return _list(res, FoodItem.fromJson);
  }

  /// The foods the user logs most, each with the amount they had last time.
  static Future<List<RecentFood>> getRecentFoods() async {
    final res = await get('/foods/recent');
    return _list(res, RecentFood.fromJson);
  }

  static Future<FoodItem> getFood(int id) async {
    final res = await get('/foods/$id');
    return FoodItem.fromJson(res as Map<String, dynamic>);
  }

  static Future<List<dynamic>> searchUsda(String query) async {
    final data = await get('/foods/usda/search', {'q': query});
    if (data is Map && data['foods'] is List) {
      return data['foods'] as List<dynamic>;
    }
    if (data is List) return data;
    return [];
  }

  static Future<Map<String, dynamic>> importUsda(int fdcId) async {
    final res = await post('/foods/usda/$fdcId/import', {});
    notifyDataChanged({DataScope.foods});
    return res;
  }

  static Future<FoodItem> createCustomFood(CustomFoodInput input) async {
    final res = await post('/foods/custom', input.toJson());
    notifyDataChanged({DataScope.foods});
    return FoodItem.fromJson(res as Map<String, dynamic>);
  }

  static Future<FoodItem> updateCustomFood(
      int id, CustomFoodInput input) async {
    final res = await patch('/foods/custom/$id', input.toJson());
    notifyDataChanged({DataScope.foods});
    return FoodItem.fromJson(res as Map<String, dynamic>);
  }

  static Future<void> deleteCustomFood(int id) async {
    await delete('/foods/custom/$id');
    notifyDataChanged({DataScope.foods});
  }

  static Future<FoodPortion> addPortion(
    int foodId,
    String name,
    double grams, {
    double quantity = 1,
  }) async {
    final res = await post('/foods/$foodId/portions', {
      'name': name,
      'grams': grams,
      'quantity': quantity,
    });
    notifyDataChanged({DataScope.foods});
    return FoodPortion.fromJson(res as Map<String, dynamic>);
  }

  static Future<void> deletePortion(int portionId) async {
    await delete('/foods/portions/$portionId');
    notifyDataChanged({DataScope.foods});
  }

  static Future<Recipe> createRecipe(RecipeInput input) async {
    final res = await post('/recipes', input.toJson());
    notifyDataChanged({DataScope.foods});
    return Recipe.fromJson(res as Map<String, dynamic>);
  }

  static Future<Recipe> getRecipe(int foodId) async {
    final res = await get('/recipes/$foodId');
    return Recipe.fromJson(res as Map<String, dynamic>);
  }

  static Future<Recipe> updateRecipe(int foodId, RecipeInput input) async {
    final res = await put('/recipes/$foodId', input.toJson());
    notifyDataChanged({DataScope.foods});
    return Recipe.fromJson(res as Map<String, dynamic>);
  }

  // ─────────────────────────────────────
  // MEALS
  // ─────────────────────────────────────

  static Future<List<Meal>> getMeals([String? date]) async {
    final params = <String, String>{};
    if (date != null) params['meal_date'] = date;
    final res = await get('/meals', params);
    return _list(res, Meal.fromJson);
  }

  static Future<void> createMeal(Map<String, dynamic> body) async {
    await post('/meals', body);
    notifyDataChanged({DataScope.meals});
  }

  static Future<Meal> updateMeal(int id, Map<String, dynamic> body) async {
    final res = await put('/meals/$id', body);
    notifyDataChanged({DataScope.meals});
    return Meal.fromJson(res as Map<String, dynamic>);
  }

  static Future<Meal> quickAddMeal({
    required String date,
    String mealType = 'snack',
    required String name,
    required double calories,
    double protein = 0,
    double carbs = 0,
    double fat = 0,
  }) async {
    final res = await post('/meals/quick', {
      'date': date,
      'meal_type': mealType,
      'name': name,
      'calories': calories,
      'protein': protein,
      'carbs': carbs,
      'fat': fat,
    });
    notifyDataChanged({DataScope.meals});
    return Meal.fromJson(res as Map<String, dynamic>);
  }

  static Future<Meal> copyMeal(
    int id, {
    required String date,
    String? mealType,
  }) async {
    final res = await post('/meals/$id/copy', {
      'date': date,
      if (mealType != null) 'meal_type': mealType,
    });
    notifyDataChanged({DataScope.meals});
    return Meal.fromJson(res as Map<String, dynamic>);
  }

  static Future<void> deleteMeal(int id) async {
    await delete('/meals/$id');
    notifyDataChanged({DataScope.meals});
  }

  static Future<Map<String, dynamic>> overrideMealCalories(
      int id, double calories) async {
    final res = await patch(
        '/meals/$id/calories', {'override_calories': calories});
    notifyDataChanged({DataScope.meals});
    return res;
  }

  // ─────────────────────────────────────
  // EXERCISES & CATALOG
  // ─────────────────────────────────────

  static Future<List<ExerciseCatalogItem>> getExerciseCatalog(
      [String? category]) async {
    final params = <String, String>{};
    if (category != null && category.isNotEmpty) {
      params['category'] = category;
    }
    final res = await get('/exercises/catalog', params);
    return _list(res, ExerciseCatalogItem.fromJson);
  }

  static Future<ExerciseCatalogItem> createCustomExercise(
      CustomExerciseInput input) async {
    final res = await post('/exercises/catalog/custom', input.toJson());
    notifyDataChanged({DataScope.exercises});
    return ExerciseCatalogItem.fromJson(res as Map<String, dynamic>);
  }

  static Future<ExerciseCatalogItem> updateCustomExercise(
      int id, CustomExerciseInput input) async {
    final res = await patch('/exercises/catalog/custom/$id', input.toJson());
    notifyDataChanged({DataScope.exercises});
    return ExerciseCatalogItem.fromJson(res as Map<String, dynamic>);
  }

  static Future<void> deleteCustomExercise(int id) async {
    await delete('/exercises/catalog/custom/$id');
    notifyDataChanged({DataScope.exercises});
  }

  static Future<List<Exercise>> getExercises([
    String? date,
    int? workoutSessionId,
  ]) async {
    final params = <String, String>{};
    if (date != null) params['exercise_date'] = date;
    if (workoutSessionId != null) {
      params['workout_session_id'] = workoutSessionId.toString();
    }
    final res = await get('/exercises', params);
    return _list(res, Exercise.fromJson);
  }

  static Future<List<WorkoutSession>> getWorkouts() async {
    final res = await get('/exercises/sessions');
    return _list(res, WorkoutSession.fromJson);
  }

  static Future<void> startWorkout(String date) async {
    await post('/exercises/sessions', {'date': date});
    notifyDataChanged({DataScope.exercises});
  }

  static Future<void> updateWorkout(int id, Map<String, dynamic> body) async {
    await patch('/exercises/sessions/$id', body);
    notifyDataChanged({DataScope.exercises});
  }

  static Future<Exercise> createExercise(Map<String, dynamic> body) async {
    final res = await post('/exercises', body);
    notifyDataChanged({DataScope.exercises});
    return Exercise.fromJson(res as Map<String, dynamic>);
  }

  static Map<String, String> _exerciseParams(int? catalogId, String? name) => {
        if (catalogId != null) 'exercise_catalog_id': catalogId.toString(),
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      };

  /// The best set of each day this exercise was done, oldest first.
  static Future<List<ExerciseProgress>> getExerciseProgress({
    int? catalogId,
    String? name,
  }) async {
    final res =
        await get('/exercises/progress', _exerciseParams(catalogId, name));
    return _list(res, ExerciseProgress.fromJson);
  }

  static Future<ExerciseHistory> getExerciseHistory({
    int? catalogId,
    String? name,
  }) async {
    final res = await get('/exercises/last', _exerciseParams(catalogId, name));
    return ExerciseHistory.fromJson(res as Map<String, dynamic>);
  }

  static Future<Exercise> updateExercise(
      int id, Map<String, dynamic> body) async {
    final res = await patch('/exercises/$id', body);
    notifyDataChanged({DataScope.exercises});
    return Exercise.fromJson(res as Map<String, dynamic>);
  }

  static Future<void> deleteExercise(int id) async {
    await delete('/exercises/$id');
    notifyDataChanged({DataScope.exercises});
  }

  // ─────────────────────────────────────
  // WEIGHT
  // ─────────────────────────────────────

  static Future<List<WeightLog>> getWeightLogs() async {
    final res = await get('/weight');
    return _list(res, WeightLog.fromJson);
  }

  static Future<Map<String, dynamic>> logWeight(
      String date, double weight) async {
    final res = await post('/weight', {'date': date, 'weight': weight});
    notifyDataChanged({DataScope.profile});
    return res;
  }

  // ─────────────────────────────────────────
  // HABITS
  // ─────────────────────────────────────────

  static Future<List<Habit>> getHabits([int days = 35, bool archived = false]) async {
    final params = {'days': days.toString()};
    if (archived) params['archived'] = 'true';
    final res = await get('/habits', params);
    return _list(res, Habit.fromJson);
  }

  static Future<List<Habit>> getArchivedHabits([int days = 35]) async {
    final res = await get('/habits/archived', {'days': days.toString()});
    return _list(res, Habit.fromJson);
  }

  static Future<Map<String, dynamic>> createHabit(
    String name, {
    String? description,
    String? color,
    int targetPerWeek = 7,
  }) async {
    final res = await post('/habits', {
      'name': name,
      if (description != null) 'description': description,
      if (color != null) 'color': color,
      'target_per_week': targetPerWeek,
    });
    notifyDataChanged({DataScope.habits});
    return res;
  }

  static Future<Map<String, dynamic>> updateHabit(
    int id, {
    String? name,
    String? description,
    String? color,
    int? targetPerWeek,
    bool? isArchived,
  }) async {
    final body = <String, dynamic>{
      if (name != null) 'name': name,
      if (description != null) 'description': description,
      if (color != null) 'color': color,
      if (targetPerWeek != null) 'target_per_week': targetPerWeek,
      if (isArchived != null) 'is_archived': isArchived,
    };
    final res = await patch('/habits/$id', body);
    notifyDataChanged({DataScope.habits});
    return res;
  }

  static Future<void> deleteHabit(int id) async {
    await delete('/habits/$id');
    notifyDataChanged({DataScope.habits});
  }

  static Future<Map<String, dynamic>> archiveHabit(int id) async {
    final res = await post('/habits/$id/archive', {});
    notifyDataChanged({DataScope.habits});
    return res;
  }

  static Future<Map<String, dynamic>> restoreHabit(int id) async {
    final res = await post('/habits/$id/restore', {});
    notifyDataChanged({DataScope.habits});
    return res;
  }

  static Future<Map<String, dynamic>> logHabit(
      int habitId, String date, bool completed) async {
    final res = await post('/habits/$habitId/logs',
        {'date': date, 'completed': completed});
    notifyDataChanged({DataScope.habits});
    return res;
  }

  static Future<void> deleteHabitLog(int habitId, String date) async {
    await delete('/habits/$habitId/logs/$date');
    notifyDataChanged({DataScope.habits});
  }

  /// Returns per-day habit activity for activity ring rendering.
  static Future<List<HabitActivityDay>> getHabitActivity({
    String? dateFrom,
    String? dateTo,
  }) async {
    final params = <String, String>{};
    if (dateFrom != null) params['date_from'] = dateFrom;
    if (dateTo != null) params['date_to'] = dateTo;
    final res = await get('/habits/activity', params);
    return _list(res, HabitActivityDay.fromJson);
  }

  // ─────────────────────────────────────
  // SUMMARY
  // ─────────────────────────────────────

  static Future<List<DailySummary>> getAllSummaries() async {
    final res = await get('/summary');
    return _list(res, DailySummary.fromJson);
  }

  static Future<DailySummary> getSummary(String date) async {
    final res = await get('/summary/$date');
    return DailySummary.fromJson(res as Map<String, dynamic>);
  }

  // ─────────────────────────────────────────
  // GOALS
  // ─────────────────────────────────────────

  static Future<UserGoal> getGoal() async {
    final res = await get('/goals');
    return UserGoal.fromJson(res as Map<String, dynamic>);
  }

  static Future<UserGoal> upsertGoal(UserGoal goal) async {
    final payload = goal.toJson()..remove('id');
    final res = await post('/goals', payload);
    notifyDataChanged({DataScope.goal});
    return UserGoal.fromJson(res as Map<String, dynamic>);
  }

  // ─────────────────────────────────────────
  // RECOMMENDATIONS
  // ─────────────────────────────────────────

  static Future<Recommendation> getTodayRecommendation([String? type]) async {
    final params = <String, String>{};
    if (type != null && type.isNotEmpty) params['type'] = type;
    final res = await get('/recommendations/today', params);
    return Recommendation.fromJson(res as Map<String, dynamic>);
  }

  // ─────────────────────────────────────────
  // TRAINING ADEQUACY
  // ─────────────────────────────────────────

  static Future<TrainingAdequacy> getTrainingAdequacy([
    int? workoutSessionId,
  ]) async {
    final params = <String, String>{};
    if (workoutSessionId != null) {
      params['workout_session_id'] = workoutSessionId.toString();
    }
    final res = await get('/exercises/adequacy', params);
    return TrainingAdequacy.fromJson(res as Map<String, dynamic>);
  }
}
