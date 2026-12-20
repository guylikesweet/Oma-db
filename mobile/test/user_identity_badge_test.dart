import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/widgets/user_identity_badge.dart';

void main() {
  testWidgets('primary admin badge sits above capitalized username', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: UserIdentityBadge(
            username: 'owner',
            isAdmin: true,
            isPrimaryAdmin: true,
            nameStyle: TextStyle(color: Colors.black, fontSize: 18),
          ),
        ),
      ),
    );

    final badge = find.text('PRIMARY ADMIN');
    final username = find.text('Owner');
    expect(badge, findsOneWidget);
    expect(username, findsOneWidget);
    expect(tester.getTopLeft(badge).dy, lessThan(tester.getTopLeft(username).dy));
  });

  testWidgets('staff badge sits below capitalized username', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: UserIdentityBadge(
            username: 'operator',
            isAdmin: false,
            isPrimaryAdmin: false,
            nameStyle: TextStyle(color: Colors.black, fontSize: 18),
          ),
        ),
      ),
    );

    final username = find.text('Operator');
    final badge = find.text('STAFF');
    expect(username, findsOneWidget);
    expect(badge, findsOneWidget);
    expect(tester.getTopLeft(badge).dy, greaterThan(tester.getTopLeft(username).dy));
  });
}
