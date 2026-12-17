import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:ironbook_mobile/screens/group_trainings_screen.dart';
import 'package:ironbook_mobile/services/center_api_service.dart';

import 'support/token_provider.dart';

void main() {
  testWidgets(
    'Classes handles immediate missing credentials on load and Retry',
    (tester) async {
      final tokens = FakeAccessTokenProvider(null);
      final client = MockClient(
        (_) async => fail('No request without credentials'),
      );
      addTearDown(client.close);
      await tester.pumpWidget(
        MaterialApp(
          home: GroupTrainingsScreen(
            centerId: 7,
            centerName: 'Center A',
            centerApiService: CenterApiService(
              apiBaseUrl: 'http://localhost',
              client: client,
              accessTokenProvider: tokens,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Please log in to continue.'), findsOneWidget);
      expect(tokens.reads, 1);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Please log in to continue.'), findsOneWidget);
      expect(tokens.reads, 2);
      expect(tester.takeException(), isNull);
    },
  );
}
