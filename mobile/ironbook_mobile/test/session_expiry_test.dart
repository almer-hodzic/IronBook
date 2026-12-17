import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ironbook_mobile/main.dart';
import 'package:ironbook_mobile/screens/center_list_screen.dart';
import 'package:ironbook_mobile/screens/group_trainings_screen.dart';
import 'package:ironbook_mobile/screens/trainer_client_details_screen.dart';
import 'package:ironbook_mobile/screens/trainer_dashboard_screen.dart';
import 'package:ironbook_mobile/services/auth_services.dart';
import 'package:ironbook_mobile/services/center_api_service.dart';

import 'member_bottom_navigation_test.dart' show centers, tab, tap;
import 'support/auth_fixture.dart';
import 'support/paged_fixture.dart';
import 'trainer_dashboard_bearer_test.dart' show requestJson;
import 'trainer_pagination_test.dart' show details;

const expired = 'Your session has expired. Please log in again.';
const base = 'http://localhost';

void main() {
  late DateTime now;
  late MemorySessionStorage storage;
  late SessionStore store;
  late AuthApiService api;
  late CenterApiService features;
  late List<String> calls;
  late Future<http.Response> Function(http.Request) respond;

  Map<String, Object> session({String role = 'Member', int id = 7}) => {
    'accountId': id,
    'username': 'member$id',
    'role': role,
    'accessToken': 'fixture-$id',
    'expiresAt': now.add(const Duration(seconds: 10)).toIso8601String(),
  };

  setUp(() {
    now = DateTime.utc(2030);
    storage = MemorySessionStorage()..value = jsonEncode(session());
    store = SessionStore(storage: storage, now: () => now);
    calls = [];
    respond = (request) async {
      final body = switch (request.url.path) {
        '/api/auth/login' => session(id: 8),
        '/api/auth/logout' => null,
        '/api/centers' => centers,
        '/api/centers/7' => centers.first,
        '/api/centers/7/group-trainings' ||
        '/api/member/notifications' => paged([]),
        '/api/trainer/dashboard/coaching-requests' => paged([requestJson]),
        '/api/trainer/dashboard/coaching-requests/8' => {...details(), 'id': 8},
        _ => throw StateError('Unexpected request: ${request.url.path}'),
      };
      return body == null
          ? http.Response('', 204)
          : http.Response(jsonEncode(body), 200);
    };
    final client = MockClient((request) {
      calls.add(request.url.path);
      return respond(request);
    });
    addTearDown(client.close);
    api = AuthApiService(apiBaseUrl: base, sessions: store, client: client);
    features = CenterApiService(
      apiBaseUrl: base,
      accessTokenProvider: store,
      client: client,
    );
  });

  Future<AuthController> restored() async {
    final controller = AuthController(api);
    addTearDown(controller.dispose);
    await controller.restore();
    expect(controller.isAuthenticated, isTrue);
    return controller;
  }

  Future<void> start(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IronBookMobileApp(authApiService: api, centerApiService: features),
    );
    await tester.pumpAndSettle();
  }

  Future<void> login(WidgetTester tester) async {
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Username'),
      'member8',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'test',
    );
    await tap(tester, find.widgetWithText(FilledButton, 'Log in'));
    expect(find.byType(CenterListScreen), findsOneWidget);
  }

  void expectExpired() {
    expect(find.text(expired), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Log in'), findsOneWidget);
    expect(find.byType(CenterListScreen, skipOffstage: false), findsNothing);
    expect(storage.value, isNull);
    expect(calls, isNot(contains('/api/auth/logout')));
  }

  test(
    'AUTH-EXP-001 expired request invalidates the controller before dispatch',
    () async {
      final controller = await restored();
      now = now.add(const Duration(seconds: 10));
      await expectLater(
        features.getMemberProfile(),
        throwsA(isA<CenterApiException>()),
      );
      expect(controller.session, isNull);
      expect(controller.errorMessage, expired);
      expect(storage.value, isNull);
      expect(calls, isEmpty);
    },
  );

  testWidgets(
    'AUTH-EXP-002 idle authenticated gate expires without a request',
    (tester) async {
      await start(tester);
      final count = calls.length;
      now = now.add(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expectExpired();
      expect(calls, hasLength(count));
    },
  );

  testWidgets(
    'AUTH-EXP-003 expiry navigating to Classes removes Member routes',
    (tester) async {
      await start(tester);
      await tap(tester, find.text('Center A'));
      now = now.add(const Duration(seconds: 11));
      await tap(tester, tab('Classes'));
      expectExpired();
      expect(
        find.byType(GroupTrainingsScreen, skipOffstage: false),
        findsNothing,
      );
      expect(calls, isNot(contains('/api/centers/7/group-trainings')));
      expect(tester.takeException(), isNull);
    },
  );

  test('AUTH-EXP-004 concurrent failures produce one transition and no writes to the API', () async {
    final controller = await restored();
    var transitions = 0;
    controller.addListener(() => transitions++);
    now = now.add(const Duration(seconds: 11));
    await Future.wait([
      for (final operation in [
        features.getMemberProfile(),
        features.getMyTrainings(),
        features.enrollGroupTraining(centerId: 7, groupTrainingId: 22),
      ])
        expectLater(operation, throwsA(isA<CenterApiException>())),
    ]);
    expect(transitions, 1);
    expect(controller.session, isNull);
    expect(storage.value, isNull);
    expect(calls, isEmpty);
  });

  testWidgets(
    'AUTH-EXP-005 fresh login starts with no previous center or replay',
    (tester) async {
      await start(tester);
      await tap(tester, find.text('Center A'));
      await tap(tester, tab('Classes'));
      now = now.add(const Duration(seconds: 11));
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expectExpired();
      await login(tester);
      expect((await store.load())!.accountId, 8);
      await tap(tester, tab('Classes'));
      expect(find.text('Please select a center first.'), findsOneWidget);
      expect(calls.where((p) => p.endsWith('/group-trainings')), hasLength(1));
    },
  );

  test('AUTH-EXP-006 delayed old 401 cannot clear a newer login', () async {
    final controller = await restored();
    final normal = respond;
    final started = Completer<void>();
    final delayed = Completer<http.Response>();
    respond = (request) {
      started.complete();
      return delayed.future;
    };
    final failure = expectLater(
      features.getMemberProfile(),
      throwsA(
        isA<CenterApiException>().having((e) => e.statusCode, 'status', 401),
      ),
    );
    await started.future;
    now = now.add(const Duration(seconds: 11));
    controller.checkExpiry();
    respond = normal;
    expect(await controller.login('member8', 'test'), isTrue);
    delayed.complete(http.Response('', 401));
    await failure;
    expect(controller.session!.accountId, 8);
    expect((await store.load())!.accountId, 8);
  });

  test(
    'a stale secure read cannot delete or supply credentials after re-login',
    () async {
      final controller = await restored();
      final oldValue = storage.value;
      final delayed = Completer<String?>();
      storage.pendingRead = delayed;
      final read = store.getAccessToken();
      await Future<void>.delayed(Duration.zero);
      now = now.add(const Duration(seconds: 11));
      controller.checkExpiry();
      expect(await controller.login('member8', 'test'), isTrue);
      storage.pendingRead = null;
      delayed.complete(oldValue);
      expect(await read, isNull);
      expect(controller.session!.accountId, 8);
      expect((await store.load())!.accountId, 8);
    },
  );

  for (final status in [401, 403]) {
    test(
      'AUTH-EXP-007 HTTP $status alone does not clear local credentials',
      () async {
        final controller = await restored();
        final saved = storage.value;
        respond = (_) async => http.Response('', status);
        await expectLater(
          features.getMemberProfile(),
          throwsA(isA<CenterApiException>()),
        );
        expect(controller.isAuthenticated, isTrue);
        expect(storage.value, saved);
        expect(calls, ['/api/member/profile']);
      },
    );
  }

  test('AUTH-EXP-008 offline request preserves authentication', () async {
    final controller = await restored();
    final saved = storage.value;
    respond = (_) async => throw http.ClientException('offline');
    await expectLater(
      features.getMemberProfile(),
      throwsA(isA<CenterApiException>()),
    );
    expect(controller.isAuthenticated, isTrue);
    expect(storage.value, saved);
    expect(calls, hasLength(1));
  });

  test(
    'AUTH-EXP-009 temporary storage errors preserve a valid session',
    () async {
      final controller = await restored();
      final saved = storage.value;
      storage.failRead = true;
      await expectLater(
        features.getMemberProfile(),
        throwsA(isA<CenterApiException>()),
      );
      expect(controller.isAuthenticated, isTrue);
      expect(storage.value, saved);
      storage.failRead = false;
      expect((await store.load())!.accountId, 7);
      expect(calls, isEmpty);
    },
  );

  test('missing credentials invalidate without claiming expiry', () async {
    final controller = await restored();
    storage.value = null;
    expect(await store.getAccessToken(), isNull);
    expect(controller.session, isNull);
    expect(controller.errorMessage, isNot(expired));
  });

  testWidgets('AUTH-EXP-010 explicit logout clears Member center selection', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Center A'));
    await tap(tester, tab('Home'));
    await tap(tester, find.byTooltip('Log out'));
    expect(find.text(expired), findsNothing);
    await login(tester);
    await tap(tester, tab('Trainers'));
    expect(find.text('Please select a center first.'), findsOneWidget);
  });

  testWidgets(
    'AUTH-EXP-011 expiry removes pushed Trainer details and dashboard',
    (tester) async {
      storage.value = jsonEncode(session(role: 'Trainer'));
      await start(tester);
      expect(find.byType(TrainerDashboardScreen), findsOneWidget);
      await tap(tester, find.text('Member One'));
      expect(find.byType(TrainerClientDetailsScreen), findsOneWidget);
      now = now.add(const Duration(seconds: 11));
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expectExpired();
      expect(
        find.byType(TrainerClientDetailsScreen, skipOffstage: false),
        findsNothing,
      );
      expect(
        find.byType(TrainerDashboardScreen, skipOffstage: false),
        findsNothing,
      );
    },
  );

  testWidgets('AUTH-EXP-012 resume checks wall time before the timer fires', (
    tester,
  ) async {
    await start(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(hours: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expectExpired();
  });
}
