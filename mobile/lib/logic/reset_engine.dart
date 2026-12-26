import '../models/suzu_models.dart';

class ResetWindow {
  const ResetWindow({
    required this.windowStartUtc,
    required this.nextResetUtc,
  });

  final DateTime windowStartUtc;
  final DateTime nextResetUtc;

  Duration remainingFrom(DateTime nowUtc) {
    final diff = nextResetUtc.difference(nowUtc.toUtc());
    return diff.isNegative ? Duration.zero : diff;
  }
}

class ResetEngine {
  const ResetEngine._();

  static ResetWindow computeResetWindow(ResetRule rule, DateTime nowUtc) {
    final utcNow = nowUtc.toUtc();
    final offset = Duration(minutes: rule.utcOffsetMinutes);
    final shifted = utcNow.add(offset);

    final DateTime windowStartShifted;
    final DateTime windowEndShifted;

    if (rule.cadence == ResetCadence.weekly) {
      final targetWeekday = (rule.resetWeekday ?? DateTime.monday).clamp(1, 7);
      final daysSince = (shifted.weekday - targetWeekday + 7) % 7;
      final candidateDay = DateTime.utc(shifted.year, shifted.month, shifted.day)
          .subtract(Duration(days: daysSince));
      final anchor = candidateDay.add(
        Duration(hours: rule.resetHour, minutes: rule.resetMinute),
      );
      windowStartShifted =
          shifted.isBefore(anchor) ? anchor.subtract(const Duration(days: 7)) : anchor;
      windowEndShifted = windowStartShifted.add(const Duration(days: 7));
    } else {
      final anchor = DateTime.utc(
        shifted.year,
        shifted.month,
        shifted.day,
        rule.resetHour,
        rule.resetMinute,
      );
      windowStartShifted =
          shifted.isBefore(anchor) ? anchor.subtract(const Duration(days: 1)) : anchor;
      windowEndShifted = windowStartShifted.add(const Duration(days: 1));
    }

    return ResetWindow(
      windowStartUtc: windowStartShifted.subtract(offset),
      nextResetUtc: windowEndShifted.subtract(offset),
    );
  }

  static int effectiveCount(
    SuzuItem item,
    Map<String, ResetRule> rules,
    DateTime nowUtc,
  ) {
    if (item.kind == ItemKind.event && item.eventMode == EventMode.oneTime) {
      return item.progressCount.clamp(0, item.targetCount);
    }
    final ruleId = item.resetRuleId;
    if (ruleId == null) {
      return item.progressCount.clamp(0, item.targetCount);
    }
    final rule = rules[ruleId];
    if (rule == null) {
      return item.progressCount.clamp(0, item.targetCount);
    }
    final updatedAt = item.progressUpdatedAtUtc;
    if (updatedAt == null) return 0;

    final window = computeResetWindow(rule, nowUtc);
    if (updatedAt.toUtc().isBefore(window.windowStartUtc)) {
      return 0;
    }
    return item.progressCount.clamp(0, item.targetCount);
  }

  static bool isCompleted(
    SuzuItem item,
    Map<String, ResetRule> rules,
    DateTime nowUtc,
  ) {
    return effectiveCount(item, rules, nowUtc) >= item.targetCount;
  }

  static bool isEventExpired(SuzuItem item, DateTime nowUtc) {
    if (item.kind != ItemKind.event) return false;
    final ends = item.endsAtUtc;
    if (ends == null) return false;
    return !nowUtc.toUtc().isBefore(ends.toUtc());
  }

  static bool isEventUpcoming(SuzuItem item, DateTime nowUtc) {
    if (item.kind != ItemKind.event) return false;
    final starts = item.startsAtUtc;
    if (starts == null) return false;
    return nowUtc.toUtc().isBefore(starts.toUtc());
  }

  static UrgencyTier eventUrgency(SuzuItem item, DateTime nowUtc) {
    if (item.kind != ItemKind.event || item.endsAtUtc == null) {
      return UrgencyTier.normal;
    }
    final remaining = item.endsAtUtc!.toUtc().difference(nowUtc.toUtc());
    if (remaining < const Duration(hours: 24)) {
      return UrgencyTier.critical;
    }
    if (remaining < const Duration(hours: 72)) {
      return UrgencyTier.soon;
    }
    return UrgencyTier.normal;
  }

  static Duration? eventRemaining(SuzuItem item, DateTime nowUtc) {
    if (item.kind != ItemKind.event || item.endsAtUtc == null) return null;
    final diff = item.endsAtUtc!.toUtc().difference(nowUtc.toUtc());
    return diff.isNegative ? Duration.zero : diff;
  }

  static String formatDurationShort(Duration d) {
    if (d.isNegative || d.inSeconds < 60) return '<1m';
    if (d.inDays >= 1) {
      final hours = d.inHours % 24;
      return hours > 0 ? '${d.inDays}d ${hours}h' : '${d.inDays}d';
    }
    if (d.inHours >= 1) {
      final mins = d.inMinutes % 60;
      return mins > 0 ? '${d.inHours}h ${mins}m' : '${d.inHours}h';
    }
    return '${d.inMinutes}m';
  }

  static String formatResetCountdown(Duration d) {
    final totalSec = d.isNegative ? 0 : d.inSeconds;
    final days = totalSec ~/ 86400;
    final hours = (totalSec % 86400) ~/ 3600;
    final mins = (totalSec % 3600) ~/ 60;
    final secs = totalSec % 60;
    String pad2(int n) => n.toString().padLeft(2, '0');
    if (days >= 1) {
      return '${days}d ${hours}h ${pad2(mins)}m ${pad2(secs)}s';
    }
    if (hours >= 1) {
      return '${hours}h ${pad2(mins)}m ${pad2(secs)}s';
    }
    return '${mins}m ${pad2(secs)}s';
  }

  static SuzuItem applyLocalAction(
    SuzuItem item,
    String action,
    Map<String, ResetRule> rules,
    DateTime nowUtc,
  ) {
    final utcNow = nowUtc.toUtc();
    final eff = effectiveCount(item, rules, utcNow);
    final int nextCount;

    switch (action) {
      case 'increment':
        nextCount = (eff + 1).clamp(0, item.targetCount);
        break;
      case 'complete':
        nextCount = item.targetCount;
        break;
      case 'reset':
        nextCount = 0;
        break;
      case 'toggle':
      default:
        if (item.targetCount <= 1) {
          nextCount = eff >= 1 ? 0 : 1;
        } else {
          nextCount = eff >= item.targetCount ? 0 : eff + 1;
        }
        break;
    }

    return item.copyWith(
      progressCount: nextCount,
      progressUpdatedAtUtc: utcNow,
      updatedAtUtc: utcNow,
    );
  }

  static String? resolveActionUrl(SuzuItem item) {
    final explicit = item.externalUrl?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    final code = item.promoCode?.trim();
    if (code == null || code.isEmpty) return null;
    final encoded = Uri.encodeComponent(code);
    switch (item.gameId.toLowerCase()) {
      case 'petit-planet':
        return 'https://planet.hoyoverse.com/en-us/redeem?code=$encoded';
      case 'genshin-impact':
      case 'genshin':
        return 'https://genshin.hoyoverse.com/en/gift?code=$encoded';
      case 'honkai-star-rail':
      case 'hsr':
        return 'https://hsr.hoyoverse.com/gift?code=$encoded';
      case 'zenless-zone-zero':
      case 'zzz':
        return 'https://zenless.hoyoverse.com/redemption?code=$encoded';
      default:
        return null;
    }
  }

  static int compareEvents(
    SuzuItem a,
    SuzuItem b,
    Map<String, ResetRule> rules,
    DateTime nowUtc,
  ) {
    final aDone = isCompleted(a, rules, nowUtc);
    final bDone = isCompleted(b, rules, nowUtc);
    if (aDone != bDone) return aDone ? 1 : -1;

    final aUpcoming = isEventUpcoming(a, nowUtc);
    final bUpcoming = isEventUpcoming(b, nowUtc);
    if (aUpcoming != bUpcoming) return aUpcoming ? 1 : -1;

    if (aUpcoming && bUpcoming) {
      final aStart = a.startsAtUtc;
      final bStart = b.startsAtUtc;
      if (aStart != null && bStart != null) {
        final startCmp = aStart.compareTo(bStart);
        if (startCmp != 0) return startCmp;
      }
    }

    final aEnd = a.endsAtUtc;
    final bEnd = b.endsAtUtc;
    if (aEnd != null && bEnd != null) {
      final cmp = aEnd.compareTo(bEnd);
      if (cmp != 0) return cmp;
    } else if (aEnd != null || bEnd != null) {
      return aEnd != null ? -1 : 1;
    }
    return a.sortOrder.compareTo(b.sortOrder);
  }
}
