import 'dart:convert';

const Object _unset = Object();

enum ResetCadence {
  daily,
  weekly;

  static ResetCadence fromString(String? value) {
    switch (value) {
      case 'weekly':
        return ResetCadence.weekly;
      case 'daily':
      default:
        return ResetCadence.daily;
    }
  }
}

enum ItemKind {
  event,
  routine;

  static ItemKind fromString(String? value) {
    switch (value) {
      case 'event':
        return ItemKind.event;
      case 'routine':
      default:
        return ItemKind.routine;
    }
  }
}

enum EventMode {
  oneTime('one_time'),
  dailyDuringEvent('daily_during_event');

  const EventMode(this.wireValue);
  final String wireValue;

  static EventMode? fromString(String? value) {
    switch (value) {
      case 'one_time':
        return EventMode.oneTime;
      case 'daily_during_event':
        return EventMode.dailyDuringEvent;
      default:
        return null;
    }
  }
}

enum UrgencyTier { critical, soon, normal }

class Game {
  const Game({
    required this.id,
    required this.name,
    required this.shortName,
    required this.accentColor,
    required this.defaultResetRuleId,
    this.sortOrder = 0,
    this.archived = false,
  });

  final String id;
  final String name;
  final String shortName;
  final String accentColor;
  final String defaultResetRuleId;
  final int sortOrder;
  final bool archived;

  factory Game.fromJson(Map<String, dynamic> json) {
    return Game(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Untitled',
      shortName: (json['shortName'] as String?) ?? (json['name'] as String? ?? 'Game'),
      accentColor: (json['accentColor'] as String?) ?? '#7DD3FC',
      defaultResetRuleId: (json['defaultResetRuleId'] as String?) ?? 'petit-na-daily',
      sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      archived: (json['archived'] as bool?) ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'shortName': shortName,
        'accentColor': accentColor,
        'defaultResetRuleId': defaultResetRuleId,
        'sortOrder': sortOrder,
        'archived': archived,
      };

  Game copyWith({
    String? id,
    String? name,
    String? shortName,
    String? accentColor,
    String? defaultResetRuleId,
    int? sortOrder,
    bool? archived,
  }) {
    return Game(
      id: id ?? this.id,
      name: name ?? this.name,
      shortName: shortName ?? this.shortName,
      accentColor: accentColor ?? this.accentColor,
      defaultResetRuleId: defaultResetRuleId ?? this.defaultResetRuleId,
      sortOrder: sortOrder ?? this.sortOrder,
      archived: archived ?? this.archived,
    );
  }
}

class ResetRule {
  const ResetRule({
    required this.id,
    required this.name,
    required this.cadence,
    required this.utcOffsetMinutes,
    required this.resetHour,
    this.resetMinute = 0,
    this.resetWeekday,
  });

  final String id;
  final String name;
  final ResetCadence cadence;
  final int utcOffsetMinutes;
  final int resetHour;
  final int resetMinute;
  final int? resetWeekday;

  factory ResetRule.fromJson(Map<String, dynamic> json) {
    return ResetRule(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Reset',
      cadence: ResetCadence.fromString(json['cadence'] as String?),
      utcOffsetMinutes: (json['utcOffsetMinutes'] as num?)?.toInt() ?? 0,
      resetHour: (json['resetHour'] as num?)?.toInt() ?? 0,
      resetMinute: (json['resetMinute'] as num?)?.toInt() ?? 0,
      resetWeekday: (json['resetWeekday'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'cadence': cadence.name,
        'utcOffsetMinutes': utcOffsetMinutes,
        'resetHour': resetHour,
        'resetMinute': resetMinute,
        'resetWeekday': resetWeekday,
      };
}

class AutomationStatus {
  const AutomationStatus({
    required this.state,
    this.message,
    this.lastRunAtUtc,
  });

  final String state;
  final String? message;
  final DateTime? lastRunAtUtc;

  factory AutomationStatus.fromJson(Map<String, dynamic> json) {
    return AutomationStatus(
      state: (json['state'] as String?) ?? 'idle',
      message: json['message'] as String?,
      lastRunAtUtc: parseUtcTimestamp(json['lastRunAtUtc'] as String?),
    );
  }

  Map<String, dynamic> toJson() => {
        'state': state,
        'message': message,
        'lastRunAtUtc': formatUtcTimestamp(lastRunAtUtc),
      };
}

class SuzuItem {
  const SuzuItem({
    required this.id,
    required this.gameId,
    required this.kind,
    required this.title,
    this.eventMode,
    this.subtitle,
    this.promoCode,
    this.externalUrl,
    this.resetRuleId,
    this.targetCount = 1,
    this.progressCount = 0,
    this.progressUpdatedAtUtc,
    this.startsAtUtc,
    this.endsAtUtc,
    this.source = 'manual',
    this.automationStatus,
    this.sortOrder = 0,
    this.archived = false,
    required this.updatedAtUtc,
  });

  final String id;
  final String gameId;
  final ItemKind kind;
  final EventMode? eventMode;
  final String title;
  final String? subtitle;
  final String? promoCode;
  final String? externalUrl;
  final String? resetRuleId;
  final int targetCount;
  final int progressCount;
  final DateTime? progressUpdatedAtUtc;
  final DateTime? startsAtUtc;
  final DateTime? endsAtUtc;
  final String source;
  final AutomationStatus? automationStatus;
  final int sortOrder;
  final bool archived;
  final DateTime updatedAtUtc;

  factory SuzuItem.fromJson(Map<String, dynamic> json) {
    final kind = ItemKind.fromString(json['kind'] as String?);
    final rawAuto = json['automationStatus'];
    return SuzuItem(
      id: (json['id'] as String?) ?? '',
      gameId: (json['gameId'] as String?) ?? 'petit-planet',
      kind: kind,
      eventMode: kind == ItemKind.event
          ? (EventMode.fromString(json['eventMode'] as String?) ?? EventMode.oneTime)
          : null,
      title: (json['title'] as String?) ?? '',
      subtitle: json['subtitle'] as String?,
      promoCode: json['promoCode'] as String?,
      externalUrl: json['externalUrl'] as String?,
      resetRuleId: json['resetRuleId'] as String?,
      targetCount: ((json['targetCount'] as num?)?.toInt() ?? 1).clamp(1, 999),
      progressCount: ((json['progressCount'] as num?)?.toInt() ?? 0).clamp(0, 999),
      progressUpdatedAtUtc: parseUtcTimestamp(json['progressUpdatedAtUtc'] as String?),
      startsAtUtc: parseUtcTimestamp(json['startsAtUtc'] as String?),
      endsAtUtc: parseUtcTimestamp(json['endsAtUtc'] as String?),
      source: (json['source'] as String?) ?? 'manual',
      automationStatus: rawAuto is Map<String, dynamic>
          ? AutomationStatus.fromJson(rawAuto)
          : null,
      sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      archived: (json['archived'] as bool?) ?? false,
      updatedAtUtc:
          parseUtcTimestamp(json['updatedAtUtc'] as String?) ?? DateTime.now().toUtc(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'gameId': gameId,
        'kind': kind.name,
        'eventMode': eventMode?.wireValue,
        'title': title,
        'subtitle': subtitle,
        'promoCode': promoCode,
        'externalUrl': externalUrl,
        'resetRuleId': resetRuleId,
        'targetCount': targetCount,
        'progressCount': progressCount,
        'progressUpdatedAtUtc': formatUtcTimestamp(progressUpdatedAtUtc),
        'startsAtUtc': formatUtcTimestamp(startsAtUtc),
        'endsAtUtc': formatUtcTimestamp(endsAtUtc),
        'source': source,
        'automationStatus': automationStatus?.toJson(),
        'sortOrder': sortOrder,
        'archived': archived,
        'updatedAtUtc': formatUtcTimestamp(updatedAtUtc),
      };

  SuzuItem copyWith({
    String? id,
    String? gameId,
    ItemKind? kind,
    Object? eventMode = _unset,
    String? title,
    Object? subtitle = _unset,
    Object? promoCode = _unset,
    Object? externalUrl = _unset,
    Object? resetRuleId = _unset,
    int? targetCount,
    int? progressCount,
    Object? progressUpdatedAtUtc = _unset,
    Object? startsAtUtc = _unset,
    Object? endsAtUtc = _unset,
    String? source,
    Object? automationStatus = _unset,
    int? sortOrder,
    bool? archived,
    DateTime? updatedAtUtc,
  }) {
    return SuzuItem(
      id: id ?? this.id,
      gameId: gameId ?? this.gameId,
      kind: kind ?? this.kind,
      eventMode: identical(eventMode, _unset) ? this.eventMode : eventMode as EventMode?,
      title: title ?? this.title,
      subtitle: identical(subtitle, _unset) ? this.subtitle : subtitle as String?,
      promoCode: identical(promoCode, _unset) ? this.promoCode : promoCode as String?,
      externalUrl:
          identical(externalUrl, _unset) ? this.externalUrl : externalUrl as String?,
      resetRuleId:
          identical(resetRuleId, _unset) ? this.resetRuleId : resetRuleId as String?,
      targetCount: targetCount ?? this.targetCount,
      progressCount: progressCount ?? this.progressCount,
      progressUpdatedAtUtc: identical(progressUpdatedAtUtc, _unset)
          ? this.progressUpdatedAtUtc
          : progressUpdatedAtUtc as DateTime?,
      startsAtUtc:
          identical(startsAtUtc, _unset) ? this.startsAtUtc : startsAtUtc as DateTime?,
      endsAtUtc: identical(endsAtUtc, _unset) ? this.endsAtUtc : endsAtUtc as DateTime?,
      source: source ?? this.source,
      automationStatus: identical(automationStatus, _unset)
          ? this.automationStatus
          : automationStatus as AutomationStatus?,
      sortOrder: sortOrder ?? this.sortOrder,
      archived: archived ?? this.archived,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
    );
  }
}

class SuzuSnapshot {
  const SuzuSnapshot({
    this.version = 1,
    required this.serverTimeUtc,
    required this.games,
    required this.resetRules,
    required this.items,
  });

  final int version;
  final DateTime serverTimeUtc;
  final List<Game> games;
  final List<ResetRule> resetRules;
  final List<SuzuItem> items;

  Map<String, ResetRule> get rulesById => {for (final r in resetRules) r.id: r};

  Map<String, Game> get gamesById => {for (final g in games) g.id: g};

  factory SuzuSnapshot.fromJson(Map<String, dynamic> json) {
    final rawGames = (json['games'] as List<dynamic>?) ?? const [];
    final rawRules = (json['resetRules'] as List<dynamic>?) ?? const [];
    final rawItems = (json['items'] as List<dynamic>?) ?? const [];
    return SuzuSnapshot(
      version: (json['version'] as num?)?.toInt() ?? 1,
      serverTimeUtc:
          parseUtcTimestamp(json['serverTimeUtc'] as String?) ?? DateTime.now().toUtc(),
      games: rawGames
          .whereType<Map<String, dynamic>>()
          .map(Game.fromJson)
          .toList(growable: false),
      resetRules: rawRules
          .whereType<Map<String, dynamic>>()
          .map(ResetRule.fromJson)
          .toList(growable: false),
      items: rawItems
          .whereType<Map<String, dynamic>>()
          .map(SuzuItem.fromJson)
          .toList(growable: false),
    );
  }

  static SuzuSnapshot? tryParseJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return SuzuSnapshot.fromJson(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'serverTimeUtc': formatUtcTimestamp(serverTimeUtc),
        'games': games.map((g) => g.toJson()).toList(growable: false),
        'resetRules': resetRules.map((r) => r.toJson()).toList(growable: false),
        'items': items.map((i) => i.toJson()).toList(growable: false),
      };

  String toJsonString() => jsonEncode(toJson());

  SuzuSnapshot copyWith({
    int? version,
    DateTime? serverTimeUtc,
    List<Game>? games,
    List<ResetRule>? resetRules,
    List<SuzuItem>? items,
  }) {
    return SuzuSnapshot(
      version: version ?? this.version,
      serverTimeUtc: serverTimeUtc ?? this.serverTimeUtc,
      games: games ?? this.games,
      resetRules: resetRules ?? this.resetRules,
      items: items ?? this.items,
    );
  }
}

DateTime? parseUtcTimestamp(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final parsed = DateTime.tryParse(raw.trim());
  return parsed?.toUtc();
}

String? formatUtcTimestamp(DateTime? dt) {
  if (dt == null) return null;
  final u = dt.toUtc();
  final y = u.year.toString().padLeft(4, '0');
  final mo = u.month.toString().padLeft(2, '0');
  final d = u.day.toString().padLeft(2, '0');
  final h = u.hour.toString().padLeft(2, '0');
  final mi = u.minute.toString().padLeft(2, '0');
  final s = u.second.toString().padLeft(2, '0');
  return '$y-$mo-${d}T$h:$mi:${s}Z';
}
