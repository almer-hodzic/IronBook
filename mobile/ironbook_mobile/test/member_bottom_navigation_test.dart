import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ironbook_mobile/main.dart';
import 'package:ironbook_mobile/screens/center_details_screen.dart';
import 'package:ironbook_mobile/screens/group_trainings_screen.dart';
import 'package:ironbook_mobile/screens/member_profile_screen.dart';
import 'package:ironbook_mobile/screens/my_trainings_screen.dart';
import 'package:ironbook_mobile/screens/trainer_dashboard_screen.dart';
import 'package:ironbook_mobile/screens/trainers_screen.dart';
import 'package:ironbook_mobile/services/center_api_service.dart';
import 'package:ironbook_mobile/widgets/ironbook_mobile_components.dart';

import 'member_discovery_bearer_test.dart' show groupJson;
import 'member_profile_test.dart' show profile;
import 'support/auth_fixture.dart';
import 'support/paged_fixture.dart';

const centers = [
  {'id': 7, 'name': 'Center A', 'location': 'Marijin Dvor', 'isActive': true},
  {'id': 8, 'name': 'Center B', 'location': 'Grbavica', 'isActive': true},
];
const trainer = {
  'id': 11,
  'centerId': 7,
  'centerName': 'Center A',
  'centerLocation': 'Marijin Dvor',
  'firstName': 'Sara',
  'lastName': 'Demo',
  'fullName': 'Sara Demo',
  'email': 'sara@example.com',
};

Finder tab(String label) => find.descendant(
  of: find.byType(IronBookBottomNav),
  matching: find.text(label),
);

Future<void> tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void expectActive(WidgetTester tester, String label) {
  expect(
    tester
        .widget<IronBookBottomNav>(find.byType(IronBookBottomNav))
        .activeLabel,
    label,
  );
  expect(tester.widget<Text>(tab(label)).style!.color, Colors.white);
}

void main() {
  late AuthFixture auth;
  late List<String> paths;
  late Completer<http.Response> enrollment;

  Future<void> start(WidgetTester tester, {String role = 'Member'}) async {
    auth = AuthFixture()..persist(role: role);
    addTearDown(auth.api.dispose);
    paths = [];
    enrollment = Completer<http.Response>();
    var joined = false;
    final client = MockClient((request) async {
      final path = request.url.path;
      paths.add(path);
      final group = {
        ...groupJson,
        'centerName': 'Center A',
        'isEnrolled': joined,
        'enrolledCount': joined ? 1 : 0,
        'availableSpots': joined ? 9 : 10,
      };
      if (path == '/api/centers/7/group-trainings/22/enroll') {
        final response = await enrollment.future;
        joined = true;
        return response;
      }
      final data = switch (path) {
        '/api/centers' => centers,
        '/api/centers/7' => centers.first,
        '/api/centers/8' => centers.last,
        '/api/centers/7/group-trainings' => paged([group]),
        '/api/centers/7/group-trainings/22' => group,
        '/api/centers/8/group-trainings' => paged([]),
        '/api/centers/7/trainers' => [trainer],
        '/api/centers/7/trainers/11' => trainer,
        '/api/centers/8/trainers' => [],
        '/api/member/profile' => profile(),
        '/api/member/my-trainings' ||
        '/api/member/notifications' ||
        '/api/trainer/dashboard/coaching-requests' => paged([]),
        _ => throw StateError('Unexpected request: $path'),
      };
      return http.Response(jsonEncode(data), 200);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(480, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IronBookMobileApp(
        authApiService: auth.api,
        centerApiService: CenterApiService(
          client: client,
          apiBaseUrl: 'http://localhost',
          accessTokenProvider: auth.api.sessions,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('all five Member labels fit and respond on a narrow bar', (
    tester,
  ) async {
    final taps = <MemberTab>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 288, // 320 logical pixels minus the shell's side padding.
            child: MemberNavigation(
              selectedCenterId: null,
              onSelectCenter: (_) {},
              onTab: taps.add,
              child: const IronBookBottomNav(),
            ),
          ),
        ),
      ),
    );
    for (final label in [
      'Home',
      'Classes',
      'Trainers',
      'My Trainings',
      'Profile',
    ]) {
      expect(tester.getRect(tab(label)).right, lessThanOrEqualTo(288));
      await tester.tap(tab(label));
    }
    expect(taps, MemberTab.values);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home selection hint does not block other tabs', (tester) async {
    await start(tester);
    await tap(tester, tab('Classes'));
    expectActive(tester, 'Home');
    expect(find.text('Please select a center first.'), findsOneWidget);
    await tap(tester, tab('My Trainings'));
    expectActive(tester, 'My Trainings');
    expect(paths.where((path) => path.startsWith('/api/centers/')), isEmpty);
  });

  for (final label in ['Classes', 'Trainers']) {
    testWidgets('$label requires explicit selection even from Profile', (
      tester,
    ) async {
      await start(tester);
      expectActive(tester, 'Home');
      await tap(tester, tab('Profile'));
      expectActive(tester, 'Profile');
      expect(find.byType(MemberProfileScreen), findsOneWidget);
      await tap(tester, tab(label));
      expectActive(tester, 'Home');
      expect(find.text('Please select a center first.'), findsOneWidget);
      expect(paths.where((path) => path.startsWith('/api/centers/')), isEmpty);
    });
  }

  testWidgets(
    'global tabs never access Trainer Dashboard or stack duplicates',
    (tester) async {
      await start(tester);
      expect(tab('Dashboard'), findsNothing);
      for (var i = 0; i < 3; i++) {
        await tap(tester, tab('Profile'));
        await tap(tester, tab('My Trainings'));
        expectActive(tester, 'My Trainings');
        await tap(tester, tab('My Trainings'));
      }
      expect(paths.where((p) => p == '/api/member/my-trainings'), hasLength(3));
      expect(paths.where((p) => p.startsWith('/api/trainer/')), isEmpty);
      expect(
        find.byType(MyTrainingsScreen, skipOffstage: false),
        findsOneWidget,
      );
      expect(
        find.byType(MemberProfileScreen, skipOffstage: false),
        findsNothing,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expectActive(tester, 'Home');
      expect(paths.where((p) => p == '/api/centers'), hasLength(1));
    },
  );

  testWidgets('explicit center follows both listings across Home and changes', (
    tester,
  ) async {
    await start(tester);
    for (final center in centers) {
      final id = center['id'];
      await tap(tester, find.text(center['name'] as String));
      expect(find.byType(CenterDetailsScreen), findsOneWidget);
      await tap(tester, tab('Classes'));
      expectActive(tester, 'Classes');
      expect(
        tester
            .widget<GroupTrainingsScreen>(find.byType(GroupTrainingsScreen))
            .centerId,
        id,
      );
      expect(paths, contains('/api/centers/$id/group-trainings'));
      await tap(tester, tab('Home'));
      expect(find.text('Active'), findsOneWidget);
      await tap(tester, tab('Trainers'));
      expectActive(tester, 'Trainers');
      expect(
        tester.widget<TrainersScreen>(find.byType(TrainersScreen)).centerId,
        id,
      );
      expect(paths, contains('/api/centers/$id/trainers'));
      await tap(tester, tab('Classes'));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expectActive(tester, 'Home');
    }
    expect(paths.where((p) => p == '/api/centers'), hasLength(1));
  });

  testWidgets(
    'details support ordinary Back and return to the selected listing',
    (tester) async {
      await start(tester);
      await tap(tester, find.text('Center A'));
      await tap(tester, find.text('View Trainers'));
      await tap(tester, find.text('View Details'));
      expect(find.text('Start Training Request'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(TrainersScreen), findsOneWidget);
      await tap(tester, find.text('View Details'));
      await tap(tester, tab('Trainers'));
      expect(find.byType(TrainersScreen), findsOneWidget);
      expect(find.text('Sara Demo'), findsOneWidget);
      await tap(tester, tab('Classes'));
      await tap(tester, find.text('View Details'));
      await tap(tester, tab('Classes'));
      expect(find.byType(GroupTrainingsScreen), findsOneWidget);
      expect(find.text('Strength session'), findsOneWidget);
    },
  );

  testWidgets('join blocks tab changes until the enrollment is confirmed', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Center A'));
    await tap(tester, tab('Classes'));
    await tap(tester, find.text('View Details'));
    await tester.ensureVisible(find.text('Join Training'));
    await tester.tap(find.text('Join Training'));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(tab('Home'));
    await tester.pump();
    expectActive(tester, 'Classes');
    enrollment.complete(
      http.Response(
        jsonEncode({
          'enrollmentId': 9,
          'groupTrainingId': 22,
          'memberProfileId': 4,
          'status': 'Enrolled',
          'enrolledAt': '2030-01-01T10:00:00Z',
        }),
        200,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('You are enrolled in this class.'), findsOneWidget);
    expect(paths.where((p) => p.endsWith('/enroll')), hasLength(1));
    expect(find.text('Enrollment confirmed.'), findsOneWidget);
    await tap(tester, tab('Home'));
    expectActive(tester, 'Home');
  });

  testWidgets('logout clears center before the next Member login', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Center A'));
    await tap(tester, tab('Home'));
    await tap(tester, find.byTooltip('Log out'));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Username'),
      'next-member',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'test',
    );
    auth.respond = (_) async => http.Response(
      jsonEncode({
        ...auth.session(),
        'accountId': 8,
        'username': 'next-member',
      }),
      200,
    );
    await tap(tester, find.widgetWithText(FilledButton, 'Log in'));
    await tap(tester, tab('Classes'));
    expect(find.text('Please select a center first.'), findsOneWidget);
    expect(paths, isNot(contains('/api/centers/7/group-trainings')));
  });

  testWidgets('Trainer Dashboard has no Member navigation', (tester) async {
    await start(tester, role: 'Trainer');
    expectActive(tester, 'Dashboard');
    expect(tab('My Trainings'), findsNothing);
    await tap(tester, tab('Home'));
    await tap(tester, tab('Profile'));
    expect(find.byType(TrainerDashboardScreen), findsOneWidget);
    expect(paths, ['/api/trainer/dashboard/coaching-requests']);
  });
}
