import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:myfit_app/auth_state.dart';
import 'package:myfit_app/services/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef Handler = Future<http.Response> Function(http.Request request);

Future<T> withServer<T>(Handler handler, Future<T> Function() body) =>
    http.runWithClient(body, () => MockClient(handler));

http.Response json(String body, [int status = 200]) => http.Response(body, status,
    headers: {'content-type': 'application/json'});

Future<http.Response> healthy(http.Request r) async => switch (r.url.path) {
      '/auth/login' => json('{"access_token":"tok"}'),
      '/auth/me' => json('{"id":1,"username":"ada"}'),
      '/goals' => json('{"id":1,"goal_type":"build_muscle"}'),
      _ => json('[]'),
    };

Future<http.Response> unreachable(http.Request r) async =>
    throw http.ClientException('refused');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'auth_token': 'saved'}));

  test('unreachable server keeps the saved login and retry recovers', () async {
    final auth = AuthState();
    await withServer(unreachable, auth.restore);

    expect(await ApiClient.getToken(), 'saved');
    expect(auth.isLoggedIn, isTrue);
    expect(auth.goalStatus, GoalStatus.error);

    await withServer(healthy, auth.retry);
    expect(auth.goalStatus, GoalStatus.exists);
    expect(auth.user?.username, 'ada');
  });

  test('server error keeps the saved login', () async {
    final auth = AuthState();
    await withServer((_) async => json('{}', 500), auth.restore);

    expect(await ApiClient.getToken(), 'saved');
    expect(auth.goalStatus, GoalStatus.error);
  });

  test('expired login is cleared', () async {
    final auth = AuthState();
    await withServer((_) async => json('{"detail":"expired"}', 401), auth.restore);

    expect(await ApiClient.getToken(), isNull);
    expect(auth.isLoggedIn, isFalse);
  });

  test('login shows an error, not a spinner, when the profile fails to load',
      () async {
    SharedPreferences.setMockInitialValues({});
    final auth = AuthState();
    await withServer(
      (r) async => r.url.path == '/auth/login' ? healthy(r) : json('{}', 500),
      () => auth.login('ada', 'pw'),
    );

    expect(auth.isLoggedIn, isTrue);
    expect(auth.goalStatus, GoalStatus.error);
  });

  test('network failures surface as ApiException', () async {
    await expectLater(
      withServer(unreachable, () => ApiClient.createMeal({})),
      throwsA(isA<ApiException>()),
    );
  });
}
