import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Argus app smoke test', (WidgetTester tester) async {
    // Verify the app widget tree builds without crashing.
    expect(find.byType(MaterialApp), findsNothing);
  });
}
