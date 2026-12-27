import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suzu/data/seed_data.dart';
import 'package:suzu/main.dart';
import 'package:suzu/models/suzu_models.dart';
import 'package:suzu/services/suzu_controller.dart';
import 'package:suzu/services/suzu_storage.dart';

void main() {
  testWidgets(
      'Suzu renders synced Active Events, launches redeem URLs, toggles counters & dailies, and opens Add sheet',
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

    // Pinned active events appear at the top above routine dailies
    expect(find.text('ACTIVE EVENTS'), findsOneWidget);
    expect(find.text('Redeem Holiday Code: PEPXMAS1225'), findsOneWidget);
    expect(find.text('Season of Snowfall (v1.0 Winter Event)'), findsOneWidget);
    expect(find.text('Redeem PEPXMAS1225 ↗'), findsOneWidget);

    // Tapping Redeem chip opens the HoYoverse redemption URL directly in the browser
    await tester.tap(find.text('Redeem PEPXMAS1225 ↗'));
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
    await tester.ensureVisible(anchorsFinder);
    await tester.pumpAndSettle();
    expect(find.text('0/3'), findsOneWidget);
    await tester.tap(anchorsFinder);
    await tester.pumpAndSettle();
    expect(find.text('1/3'), findsOneWidget);

    // 1-tap daily moves into unified Completed drawer
    final mailFinder = find.text('Claim PuffPost Mail & Login Events');
    await tester.scrollUntilVisible(
      mailFinder,
      -200,
      scrollable: listScrollable,
    );
    await tester.ensureVisible(mailFinder);
    await tester.pumpAndSettle();
    await tester.tap(mailFinder);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Completed'),
      250,
      scrollable: listScrollable,
    );
    expect(find.text('Completed'), findsOneWidget);

    // Scroll back to topbar and tap + Add to open the Event / Task editor sheet
    await tester.scrollUntilVisible(
      find.text('+ Add'),
      -300,
      scrollable: listScrollable,
    );
    await tester.ensureVisible(find.text('+ Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('+ Add'));
    await tester.pumpAndSettle();
    expect(find.text('Add Item'), findsOneWidget);
    expect(find.text('Time-Limited Event'), findsOneWidget);
    expect(find.text('Recurring Task'), findsOneWidget);
  });

  testWidgets('Suzu renders top automation alert banner and launches check-in URL',
      (WidgetTester tester) async {
    final fixedNow = DateTime.utc(2026, 12, 26, 14, 0, 0);
    final seed = buildStarterSnapshot(nowUtc: fixedNow);
    final alerted = seed.copyWith(
      items: seed.items.map((i) {
        if (i.id == 'pp-hoyolab-checkin') {
          return i.copyWith(
            automationStatus: const AutomationStatus(
              state: 'needs_reauth',
              message: 'HoYoLAB session expired — refresh cookies on server',
            ),
          );
        }
        return i;
      }).toList(),
    );

    final storage = MemorySuzuStorage();
    final controller = SuzuController(
      storage: storage,
      nowProvider: () => fixedNow,
      initialSnapshot: alerted,
    );
    await controller.initialize();

    await tester.pumpWidget(SuzuApp(controller: controller));
    await tester.pumpAndSettle();

    expect(
      find.text('HoYoLAB session expired — refresh cookies on server'),
      findsOneWidget,
    );
    await tester.tap(find.text('Open ↗').first);
    await tester.pumpAndSettle();
    expect(
      storage.lastOpenedUrl,
      'https://act.hoyolab.com/planet/mx-community/signin/index.html?lang=en-us#/pages/index?act_id=e202611201450041',
    );
  });
}
