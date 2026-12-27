import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:suzu/data/seed_data.dart';
import 'package:suzu/logic/reset_engine.dart';
import 'package:suzu/models/suzu_models.dart';
import 'package:suzu/services/suzu_api_client.dart';
import 'package:suzu/services/suzu_controller.dart';
import 'package:suzu/services/suzu_storage.dart';

void main() {
  group('ResetEngine.computeResetWindow', () {
    const petitRule = ResetRule(
      id: 'petit-na-daily',
      name: 'Petit Planet NA (06:00 UTC-5)',
      cadence: ResetCadence.daily,
      utcOffsetMinutes: -300,
      resetHour: 6,
      resetMinute: 0,
    );

    const hoyolabRule = ResetRule(
      id: 'hoyolab-daily',
      name: 'HoYoLAB Web (00:00 UTC+8)',
      cadence: ResetCadence.daily,
      utcOffsetMinutes: 480,
      resetHour: 0,
      resetMinute: 0,
    );

    const ffxivWeeklyRule = ResetRule(
      id: 'ffxiv-weekly',
      name: 'FFXIV Weekly (Tue 08:00 UTC)',
      cadence: ResetCadence.weekly,
      utcOffsetMinutes: 0,
      resetHour: 8,
      resetMinute: 0,
      resetWeekday: DateTime.tuesday,
    );

    const hoyoWeeklyRule = ResetRule(
      id: 'hoyo-na-weekly',
      name: 'HoYo NA Weekly (Mon 04:00 UTC-5)',
      cadence: ResetCadence.weekly,
      utcOffsetMinutes: -300,
      resetHour: 4,
      resetMinute: 0,
      resetWeekday: DateTime.monday,
    );

    test('Petit Planet 06:00 UTC-5 rolls over at 11:00 UTC', () {
      // 05:59 UTC-5 on Dec 26 == 10:59 UTC on Dec 26 (still Dec 25 window)
      final beforeReset = DateTime.utc(2026, 12, 26, 10, 59, 0);
      final wBefore = ResetEngine.computeResetWindow(petitRule, beforeReset);
      expect(wBefore.windowStartUtc, DateTime.utc(2026, 12, 25, 11, 0, 0));
      expect(wBefore.nextResetUtc, DateTime.utc(2026, 12, 26, 11, 0, 0));

      // 06:00 UTC-5 on Dec 26 == 11:00 UTC on Dec 26 (new window)
      final atReset = DateTime.utc(2026, 12, 26, 11, 0, 0);
      final wAt = ResetEngine.computeResetWindow(petitRule, atReset);
      expect(wAt.windowStartUtc, DateTime.utc(2026, 12, 26, 11, 0, 0));
      expect(wAt.nextResetUtc, DateTime.utc(2026, 12, 27, 11, 0, 0));

      // Same fixed UTC-5 boundary holds in summer (ignores US DST)
      final summerAtReset = DateTime.utc(2026, 7, 10, 11, 0, 0);
      final wSummer = ResetEngine.computeResetWindow(petitRule, summerAtReset);
      expect(wSummer.windowStartUtc, DateTime.utc(2026, 7, 10, 11, 0, 0));
    });

    test('HoYoLAB 00:00 UTC+8 rolls over at 16:00 UTC', () {
      final before = DateTime.utc(2026, 12, 26, 15, 59, 59);
      final wBefore = ResetEngine.computeResetWindow(hoyolabRule, before);
      expect(wBefore.windowStartUtc, DateTime.utc(2026, 12, 25, 16, 0, 0));
      expect(wBefore.nextResetUtc, DateTime.utc(2026, 12, 26, 16, 0, 0));

      final at = DateTime.utc(2026, 12, 26, 16, 0, 0);
      final wAt = ResetEngine.computeResetWindow(hoyolabRule, at);
      expect(wAt.windowStartUtc, DateTime.utc(2026, 12, 26, 16, 0, 0));
    });

    test('FFXIV weekly Tuesday 08:00 UTC rolls over accurately', () {
      // Dec 29, 2026 is a Tuesday
      final beforeTue = DateTime.utc(2026, 12, 29, 7, 59, 0);
      final wBefore = ResetEngine.computeResetWindow(ffxivWeeklyRule, beforeTue);
      expect(wBefore.windowStartUtc, DateTime.utc(2026, 12, 22, 8, 0, 0));
      expect(wBefore.nextResetUtc, DateTime.utc(2026, 12, 29, 8, 0, 0));

      final atTue = DateTime.utc(2026, 12, 29, 8, 0, 0);
      final wAt = ResetEngine.computeResetWindow(ffxivWeeklyRule, atTue);
      expect(wAt.windowStartUtc, DateTime.utc(2026, 12, 29, 8, 0, 0));
      expect(wAt.nextResetUtc, DateTime.utc(2027, 1, 5, 8, 0, 0));
    });

    test('HoYo NA weekly Monday 04:00 UTC-5 rolls over at Monday 09:00 UTC', () {
      // Dec 28, 2026 is Monday
      final beforeMon = DateTime.utc(2026, 12, 28, 8, 59, 0);
      final wBefore = ResetEngine.computeResetWindow(hoyoWeeklyRule, beforeMon);
      expect(wBefore.windowStartUtc, DateTime.utc(2026, 12, 21, 9, 0, 0));
      expect(wBefore.nextResetUtc, DateTime.utc(2026, 12, 28, 9, 0, 0));
    });
  });

  group('Effective progress, counters & events', () {
    final seed = buildStarterSnapshot(nowUtc: DateTime.utc(2026, 12, 26, 5, 0, 0));
    final rules = seed.rulesById;

    test('Routine task resets to 0 after Petit Planet 06:00 UTC-5 boundary', () {
      final mail = seed.items.firstWhere((i) => i.id == 'pp-puffpost-mail');
      final doneAt = DateTime.utc(2026, 12, 26, 10, 30, 0); // 05:30 UTC-5
      final checked = ResetEngine.applyLocalAction(mail, 'toggle', rules, doneAt);

      expect(ResetEngine.isCompleted(checked, rules, DateTime.utc(2026, 12, 26, 10, 59)), isTrue);
      expect(ResetEngine.effectiveCount(checked, rules, DateTime.utc(2026, 12, 26, 11, 0)), 0);
      expect(ResetEngine.isCompleted(checked, rules, DateTime.utc(2026, 12, 26, 11, 0)), isFalse);
    });

    test('Multi-step counter cycles 0/3 -> 1/3 -> 2/3 -> 3/3 -> 0/3', () {
      var anchors = seed.items.firstWhere((i) => i.id == 'pp-star-anchors');
      final now = DateTime.utc(2026, 12, 26, 14, 0, 0);

      expect(ResetEngine.effectiveCount(anchors, rules, now), 0);
      anchors = ResetEngine.applyLocalAction(anchors, 'toggle', rules, now);
      expect(ResetEngine.effectiveCount(anchors, rules, now), 1);
      anchors = ResetEngine.applyLocalAction(anchors, 'toggle', rules, now);
      expect(ResetEngine.effectiveCount(anchors, rules, now), 2);
      anchors = ResetEngine.applyLocalAction(anchors, 'toggle', rules, now);
      expect(ResetEngine.effectiveCount(anchors, rules, now), 3);
      expect(ResetEngine.isCompleted(anchors, rules, now), isTrue);
      anchors = ResetEngine.applyLocalAction(anchors, 'toggle', rules, now);
      expect(ResetEngine.effectiveCount(anchors, rules, now), 0);
    });

    test('One-time event stays completed across daily resets; daily-during-event resets daily', () {
      final codeEvent = seed.items.firstWhere((i) => i.id == 'pp-code-pepxmas1225');
      final dailyEvent = seed.items.firstWhere((i) => i.id == 'pp-event-snowfall');

      final day1 = DateTime.utc(2026, 12, 26, 14, 0, 0);
      final day2 = DateTime.utc(2026, 12, 27, 14, 0, 0);

      final claimedCode = ResetEngine.applyLocalAction(codeEvent, 'toggle', rules, day1);
      final doneDaily = ResetEngine.applyLocalAction(dailyEvent, 'toggle', rules, day1);

      expect(ResetEngine.isCompleted(claimedCode, rules, day2), isTrue);
      expect(ResetEngine.isCompleted(doneDaily, rules, day2), isFalse);
    });

    test('Event urgency tiers and expiration behave accurately', () {
      final event = seed.items.firstWhere((i) => i.id == 'pp-code-pepxmas1225');
      // endsAtUtc is 2027-01-01T10:59:59Z
      expect(
        ResetEngine.eventUrgency(event, DateTime.utc(2026, 12, 26, 10, 0, 0)),
        UrgencyTier.normal,
      );
      expect(
        ResetEngine.eventUrgency(event, DateTime.utc(2026, 12, 30, 12, 0, 0)),
        UrgencyTier.soon,
      );
      expect(
        ResetEngine.eventUrgency(event, DateTime.utc(2026, 12, 31, 18, 0, 0)),
        UrgencyTier.critical,
      );
      expect(
        ResetEngine.isEventExpired(event, DateTime.utc(2027, 1, 1, 10, 59, 58)),
        isFalse,
      );
      expect(
        ResetEngine.isEventExpired(event, DateTime.utc(2027, 1, 1, 10, 59, 59)),
        isTrue,
      );
    });

    test('resolveActionUrl prefers externalUrl and maps HoYo promo codes', () {
      final now = DateTime.utc(2026, 12, 26, 14, 0, 0);
      SuzuItem makeItem({
        required String gameId,
        String? promoCode,
        String? externalUrl,
      }) =>
          SuzuItem(
            id: 'test-$gameId',
            gameId: gameId,
            kind: ItemKind.event,
            eventMode: EventMode.oneTime,
            title: 'Code',
            promoCode: promoCode,
            externalUrl: externalUrl,
            updatedAtUtc: now,
          );

      expect(
        ResetEngine.resolveActionUrl(
          makeItem(gameId: 'petit-planet', promoCode: 'PEPXMAS1225'),
        ),
        'https://planet.hoyoverse.com/en-us/redeem?code=PEPXMAS1225',
      );
      expect(
        ResetEngine.resolveActionUrl(
          makeItem(gameId: 'genshin-impact', promoCode: 'GENSHINGIFT'),
        ),
        'https://genshin.hoyoverse.com/en/gift?code=GENSHINGIFT',
      );
      expect(
        ResetEngine.resolveActionUrl(
          makeItem(gameId: 'hsr', promoCode: 'STARRAILGIFT'),
        ),
        'https://hsr.hoyoverse.com/gift?code=STARRAILGIFT',
      );
      expect(
        ResetEngine.resolveActionUrl(
          makeItem(gameId: 'zzz', promoCode: 'ZENLESSGIFT'),
        ),
        'https://zenless.hoyoverse.com/redemption?code=ZENLESSGIFT',
      );
      expect(
        ResetEngine.resolveActionUrl(
          makeItem(
            gameId: 'petit-planet',
            promoCode: 'CUSTOM',
            externalUrl: 'https://example.com/redeem',
          ),
        ),
        'https://example.com/redeem',
      );
      expect(
        ResetEngine.resolveActionUrl(
          makeItem(gameId: 'ffxiv', promoCode: 'MOOGLE123'),
        ),
        isNull,
      );
    });

    test('Upcoming events sort after live events and are excluded from active count', () {
      final now = DateTime.utc(2026, 12, 26, 14, 0, 0);
      final liveEvent = SuzuItem(
        id: 'ev-live',
        gameId: 'petit-planet',
        kind: ItemKind.event,
        eventMode: EventMode.oneTime,
        title: 'Live Event',
        endsAtUtc: DateTime.utc(2026, 12, 30, 0, 0, 0),
        updatedAtUtc: now,
      );
      final upcomingEvent = SuzuItem(
        id: 'ev-upcoming',
        gameId: 'petit-planet',
        kind: ItemKind.event,
        eventMode: EventMode.oneTime,
        title: 'Upcoming Event',
        startsAtUtc: DateTime.utc(2026, 12, 28, 0, 0, 0),
        endsAtUtc: DateTime.utc(2026, 12, 29, 0, 0, 0),
        updatedAtUtc: now,
      );

      expect(
        ResetEngine.compareEvents(upcomingEvent, liveEvent, rules, now),
        greaterThan(0),
      );

      final ctrl = SuzuController(
        storage: MemorySuzuStorage(),
        nowProvider: () => now,
        initialSnapshot: seed.copyWith(items: [upcomingEvent, liveEvent]),
      );
      expect(ctrl.activeEvents.map((e) => e.id).toList(), ['ev-live', 'ev-upcoming']);
      expect(ctrl.uncompletedEventCount, 1);
    });

    test('Offline dirty toggles flush via /api/import instead of being clobbered on refresh',
        () async {
      final now = DateTime.utc(2026, 12, 26, 14, 0, 0);
      final storage = MemorySuzuStorage(
        serverUrl: 'https://suzu.example.test/suzu',
        apiToken: 'secret-token',
      );
      var online = false;
      var importCalls = 0;
      List<dynamic> importedItems = const [];

      final controller = SuzuController(
        storage: storage,
        nowProvider: () => now,
        initialSnapshot: buildStarterSnapshot(nowUtc: now),
        apiClientFactory: (baseUrl, apiToken) => SuzuApiClient(
          baseUrl: baseUrl,
          apiToken: apiToken,
          httpClient: MockClient((request) async {
            if (!online) {
              throw Exception('No network');
            }
            if (request.url.path.endsWith('/api/import')) {
              importCalls++;
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              importedItems = body['items'] as List<dynamic>;
              final merged = buildStarterSnapshot(nowUtc: now).copyWith(
                items: buildStarterSnapshot(nowUtc: now).items.map((item) {
                  for (final raw in importedItems.whereType<Map<String, dynamic>>()) {
                    if (raw['id'] == item.id) return SuzuItem.fromJson(raw);
                  }
                  return item;
                }).toList(),
              );
              return http.Response(merged.toJsonString(), 200);
            }
            return http.Response(buildStarterSnapshot(nowUtc: now).toJsonString(), 200);
          }),
        ),
      );

      await controller.initialize();
      await controller.toggleItem('pp-puffpost-mail');

      expect(controller.syncState, SyncState.offline);
      expect(controller.dirtyItemIds, contains('pp-puffpost-mail'));
      expect(storage.dirtyItemIds, contains('pp-puffpost-mail'));

      // Come back online and refresh: dirty item is flushed via /api/import and stays completed.
      online = true;
      await controller.refreshFromServer();

      expect(importCalls, 1);
      expect(importedItems.length, 1);
      expect((importedItems.first as Map<String, dynamic>)['id'], 'pp-puffpost-mail');
      expect(controller.dirtyItemIds, isEmpty);
      expect(controller.syncState, SyncState.synced);
      final mail = controller.snapshot.items.firstWhere((i) => i.id == 'pp-puffpost-mail');
      expect(mail.progressCount, 1);
    });

    test('automationAlertItems surfaces only non-archived alerting states', () {
      final now = DateTime.utc(2026, 12, 26, 14, 0, 0);
      final base = buildStarterSnapshot(nowUtc: now);
      final items = base.items.map((i) {
        if (i.id == 'pp-hoyolab-checkin') {
          return i.copyWith(
            automationStatus: const AutomationStatus(
              state: 'needs_reauth',
              message: 'HoYoLAB session expired',
            ),
          );
        }
        if (i.id == 'pp-puffpost-mail') {
          return i.copyWith(
            automationStatus: const AutomationStatus(state: 'ok'),
          );
        }
        return i;
      }).toList();

      final ctrl = SuzuController(
        storage: MemorySuzuStorage(),
        nowProvider: () => now,
        initialSnapshot: base.copyWith(items: items),
      );

      expect(ctrl.automationAlertItems.map((i) => i.id).toList(), [
        'pp-hoyolab-checkin',
      ]);
    });
  });
}
