import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suzu/main.dart';
import 'package:suzu/services/suzu_controller.dart';
import 'package:suzu/services/suzu_storage.dart';

void main() {
  testWidgets('Suzu renders pinned events, launches redeem URLs, toggles counters & dailies, and opens Add sheet',
      (WidgetTester tester) async {
    final fixedNow = DateTime.utc(2026, 12, 26, 14, 0, 0);
    final storage = MemorySuzuStorage();
    final controller = SuzuController(
      storage: storage,
      nowProvider: () => fixedNow,
    );
    await controller.initialize();

    await tester.pumpWidget(SuzuApp(controller: controller));
    await tester.pumpAndSettle();

    // Pinned events appear at the top above routine dailies
    expect(find.text('Pinned Events'), findsOneWidget);
    expect(find.text('Redeem Holiday Code: PEPXMAS1225'), findsOneWidget);
    expect(find.text('Season of Snowfall (v1.0 Winter Event)'), findsOneWidget);
    expect(find.text('Redeem PEPXMAS1225'), findsOneWidget);

    // Tapping Redeem chip opens the HoYoverse redemption URL directly in the browser
    await tester.tap(find.text('Redeem PEPXMAS1225'));
    await tester.pumpAndSettle();
    expect(
      storage.lastOpenedUrl,
      'https://planet.hoyoverse.com/en-us/redeem?code=PEPXMAS1225',
    );

    final listScrollable = find.byType(Scrollable).first;

    // Multi-step counter increments 0/3 -> 1/3 on tap
    final anchorsFinder = find.text('Buy Star Anchors & Run Starsea Voyages');
    await tester.scrollUntilVisible(
      anchorsFinder,
      200,
      scrollable: listScrollable,
    );
    expect(find.text('0/3'), findsOneWidget);
    await tester.tap(anchorsFinder);
    await tester.pumpAndSettle();
    expect(find.text('1/3'), findsOneWidget);

    // 1-tap daily moves into Completed section
    final mailFinder = find.text('Claim PuffPost Mail & Login Events');
    await tester.scrollUntilVisible(
      mailFinder,
      -200,
      scrollable: listScrollable,
    );
    await tester.tap(mailFinder);
    await tester.pumpAndSettle();
    expect(find.text('Completed (1)'), findsOneWidget);

    // Tapping + Add opens the Event / Task editor bottom sheet
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.text('Add to Suzu'), findsOneWidget);
    expect(find.text('Time-Limited Event'), findsOneWidget);
    expect(find.text('Recurring Task'), findsOneWidget);
  });
}
