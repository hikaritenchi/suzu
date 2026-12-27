import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../logic/reset_engine.dart';
import '../../models/suzu_models.dart';
import '../../services/suzu_controller.dart';
import 'sheets/add_game_sheet.dart';
import 'sheets/item_editor_sheet.dart';
import 'sheets/settings_sheet.dart';
import 'theme/suzu_theme.dart';
import 'widgets/suzu_bell_logo.dart';

class SuzuHomeScreen extends StatefulWidget {
  const SuzuHomeScreen({super.key, required this.controller});

  final SuzuController controller;

  @override
  State<SuzuHomeScreen> createState() => _SuzuHomeScreenState();
}

class _SuzuHomeScreenState extends State<SuzuHomeScreen>
    with WidgetsBindingObserver {
  Timer? _clockTimer;

  SuzuController get _ctrl => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startClockTimer();
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _startClockTimer() {
    _clockTimer?.cancel();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) _ctrl.tickClock();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startClockTimer();
      _ctrl.reloadFromStorageAndSync();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _clockTimer?.cancel();
      _clockTimer = null;
    }
  }

  void _openSettings() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: SuzuColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: SuzuColors.borderStrong),
      ),
      builder: (_) => SettingsSheet(controller: _ctrl),
    );
  }

  void _openAddItem({SuzuItem? existing, ItemKind initialKind = ItemKind.event}) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: SuzuColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: SuzuColors.borderStrong),
      ),
      builder: (_) => ItemEditorSheet(
        controller: _ctrl,
        existing: existing,
        initialKind: initialKind,
      ),
    );
  }

  void _openAddGame() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: SuzuColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: SuzuColors.borderStrong),
      ),
      builder: (_) => AddGameSheet(controller: _ctrl),
    );
  }

  Future<void> _copyCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied $code')),
    );
  }

  Future<void> _openExternalUrl(String url) async {
    final ok = await _ctrl.openUrl(url);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open $url')),
      );
    }
  }

  String _syncSubtitle() {
    switch (_ctrl.syncState) {
      case SyncState.synced:
        final t = _ctrl.lastSyncedAtLocal;
        if (t != null) {
          final h = t.hour.toString().padLeft(2, '0');
          final m = t.minute.toString().padLeft(2, '0');
          return 'Synced $h:$m';
        }
        return 'Synced';
      case SyncState.syncing:
        return 'Syncing…';
      case SyncState.offline:
        return 'Offline / Sync error';
      case SyncState.authError:
        return 'Token rejected — tap key';
      case SyncState.localPreview:
        return 'Local Preview';
    }
  }

  String? _computeSoonestResetLabel(
    List<SuzuItem> routines,
    Map<String, ResetRule> rules,
    DateTime now,
  ) {
    DateTime? soonest;
    for (final item in routines) {
      final rule = item.resetRuleId != null ? rules[item.resetRuleId!] : null;
      if (rule != null) {
        final next = ResetEngine.computeResetWindow(rule, now).nextResetUtc;
        if (soonest == null || next.isBefore(soonest)) {
          soonest = next;
        }
      }
    }
    if (soonest == null && rules.isNotEmpty) {
      final fallback = rules['petit-na-daily'] ?? rules.values.first;
      soonest = ResetEngine.computeResetWindow(fallback, now).nextResetUtc;
    }
    if (soonest == null) return null;
    final rem = soonest.difference(now);
    return 'Next reset in ${ResetEngine.formatResetCountdown(rem)}';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _ctrl,
      builder: (context, _) {
        final now = _ctrl.nowUtc;
        final rules = _ctrl.rulesById;
        final games = _ctrl.gamesById;
        final events = _ctrl.activeEvents;
        final remaining = _ctrl.remainingRoutines;
        final completed = _ctrl.completedItems;
        final alerts = _ctrl.automationAlertItems;
        final nextResetLabel = _computeSoonestResetLabel(remaining, rules, now);

        return Scaffold(
          backgroundColor: SuzuColors.bg,
          body: Stack(
            children: [
              // Subtle ambient top glows matching server/public/styles.css
              const Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment(0.0, -1.1),
                        radius: 1.05,
                        colors: [Color(0x217DD3FC), Color(0x000F1420)],
                        stops: [0.0, 0.7],
                      ),
                    ),
                  ),
                ),
              ),
              const Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment(0.76, -0.92),
                        radius: 0.55,
                        colors: [Color(0x17FDE68A), Color(0x000F1420)],
                        stops: [0.0, 0.68],
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: RefreshIndicator(
                  color: SuzuColors.frost,
                  backgroundColor: SuzuColors.surfaceHigh,
                  onRefresh: _ctrl.refreshFromServer,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 64),
                        children: [
                          _buildTopbar(),
                          const SizedBox(height: 16),
                          _buildGameFilterRow(),
                          if (alerts.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            _AutomationAlertBanner(
                              items: alerts,
                              onOpenUrl: _openExternalUrl,
                            ),
                          ],
                          const SizedBox(height: 18),
                          _buildSectionHeader(
                            dotColor: SuzuColors.moonGold,
                            title: 'ACTIVE EVENTS',
                            count: events.length,
                          ),
                          const SizedBox(height: 10),
                          if (events.isEmpty)
                            const _EmptyStateBox(
                              message: 'No active events or codes pending ✨',
                            )
                          else
                            ...events.map(
                              (item) => Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: _SuzuItemCard(
                                  item: item,
                                  game: games[item.gameId],
                                  showGameBadge: _ctrl.selectedGameId == null,
                                  rules: rules,
                                  nowUtc: now,
                                  onToggle: () => _ctrl.toggleItem(item.id),
                                  onEdit: () => _openAddItem(existing: item),
                                  onOpenUrl: _openExternalUrl,
                                  onCopyCode: _copyCode,
                                ),
                              ),
                            ),
                          const SizedBox(height: 14),
                          _buildSectionHeader(
                            dotColor: SuzuColors.frost,
                            title: 'DAILIES & WEEKLIES',
                            count: remaining.length,
                            trailingPill: nextResetLabel,
                          ),
                          const SizedBox(height: 10),
                          if (remaining.isEmpty)
                            const _EmptyStateBox(
                              message: 'All caught up for this reset window 🌙',
                            )
                          else
                            ...remaining.map(
                              (item) => Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: _SuzuItemCard(
                                  item: item,
                                  game: games[item.gameId],
                                  showGameBadge: _ctrl.selectedGameId == null,
                                  rules: rules,
                                  nowUtc: now,
                                  onToggle: () => _ctrl.toggleItem(item.id),
                                  onEdit: () => _openAddItem(existing: item),
                                  onOpenUrl: _openExternalUrl,
                                  onCopyCode: _copyCode,
                                ),
                              ),
                            ),
                          if (completed.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            _buildCompletedToggle(completed.length),
                            if (_ctrl.showCompleted) ...[
                              const SizedBox(height: 10),
                              ...completed.map(
                                (item) => Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: _SuzuItemCard(
                                    item: item,
                                    game: games[item.gameId],
                                    showGameBadge: _ctrl.selectedGameId == null,
                                    rules: rules,
                                    nowUtc: now,
                                    onToggle: () => _ctrl.toggleItem(item.id),
                                    onEdit: () => _openAddItem(existing: item),
                                    onOpenUrl: _openExternalUrl,
                                    onCopyCode: _copyCode,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTopbar() {
    final keyBorderColor = switch (_ctrl.syncState) {
      SyncState.authError => SuzuColors.critical.withValues(alpha: 0.65),
      SyncState.offline => SuzuColors.soon.withValues(alpha: 0.55),
      _ => SuzuColors.border,
    };
    final keyIconColor = switch (_ctrl.syncState) {
      SyncState.authError => SuzuColors.critical,
      SyncState.offline => SuzuColors.soon,
      SyncState.synced => SuzuColors.ok,
      _ => SuzuColors.textSecondary,
    };

    return Row(
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: _openSettings,
            child: Row(
              children: [
                const SuzuBellLogo(size: 46),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Suzu',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w700,
                          color: SuzuColors.moonGold,
                          letterSpacing: 0.2,
                          height: 1.15,
                        ),
                      ),
                      Text(
                        _syncSubtitle(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: _ctrl.syncState == SyncState.authError
                              ? SuzuColors.critical
                              : SuzuColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        _SquareTopbarButton(
          tooltip: 'Refresh now',
          icon: Icons.refresh_rounded,
          onTap: _ctrl.refreshFromServer,
        ),
        const SizedBox(width: 8),
        _SquareTopbarButton(
          tooltip: 'Server Token & Sync',
          icon: Icons.vpn_key_outlined,
          borderColor: keyBorderColor,
          iconColor: keyIconColor,
          onTap: _openSettings,
        ),
        const SizedBox(width: 8),
        Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _openAddItem(initialKind: ItemKind.event),
            child: Ink(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 15),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: SuzuColors.frost.withValues(alpha: 0.45),
                ),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    SuzuColors.frost.withValues(alpha: 0.22),
                    SuzuColors.upcoming.withValues(alpha: 0.14),
                  ],
                ),
              ),
              child: const Center(
                child: Text(
                  '+ Add',
                  style: TextStyle(
                    color: SuzuColors.frost,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildGameFilterRow() {
    final games = _ctrl.visibleGames;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _GamePillChip(
            label: 'All',
            active: _ctrl.selectedGameId == null,
            onTap: () => _ctrl.selectGame(null),
          ),
          const SizedBox(width: 8),
          ...games.map((g) {
            final selected = _ctrl.selectedGameId == g.id;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _GamePillChip(
                label: g.name,
                dotColor: SuzuColors.parseHex(g.accentColor),
                active: selected,
                onTap: () => _ctrl.selectGame(selected ? null : g.id),
              ),
            );
          }),
          _GamePillChip(
            label: '+ Game',
            isAdd: true,
            active: false,
            onTap: _openAddGame,
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader({
    required Color dotColor,
    required String title,
    required int count,
    String? trailingPill,
  }) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 6,
      spacing: 8,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: dotColor.withValues(alpha: 0.55),
                    blurRadius: 10,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              title,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.55,
                color: SuzuColors.textSecondary,
              ),
            ),
            const SizedBox(width: 8),
            _CountPill(count: count),
          ],
        ),
        if (trailingPill != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: SuzuColors.frost.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: SuzuColors.frost.withValues(alpha: 0.22),
              ),
            ),
            child: Text(
              trailingPill,
              style: const TextStyle(
                fontSize: 12.5,
                color: SuzuColors.frost,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildCompletedToggle(int count) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: _ctrl.toggleShowCompletedRoutines,
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: SuzuColors.surface.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: SuzuColors.border),
          ),
          child: Row(
            children: [
              AnimatedRotation(
                turns: _ctrl.showCompleted ? 0.25 : 0.0,
                duration: const Duration(milliseconds: 150),
                child: const Text(
                  '▸',
                  style: TextStyle(
                    color: SuzuColors.textSecondary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'Completed',
                style: TextStyle(
                  color: SuzuColors.textSecondary,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
              const SizedBox(width: 8),
              _CountPill(count: count),
            ],
          ),
        ),
      ),
    );
  }
}

class _SquareTopbarButton extends StatelessWidget {
  const _SquareTopbarButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.borderColor = SuzuColors.border,
    this.iconColor = SuzuColors.textSecondary,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final Color borderColor;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Ink(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: SuzuColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            child: Icon(icon, size: 19, color: iconColor),
          ),
        ),
      ),
    );
  }
}

class _GamePillChip extends StatelessWidget {
  const _GamePillChip({
    required this.label,
    required this.active,
    required this.onTap,
    this.dotColor,
    this.isAdd = false,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;
  final Color? dotColor;
  final bool isAdd;

  @override
  Widget build(BuildContext context) {
    final bg = active
        ? SuzuColors.frost.withValues(alpha: 0.16)
        : SuzuColors.surface;
    final border = isAdd
        ? SuzuColors.moonGold.withValues(alpha: 0.35)
        : active
            ? SuzuColors.frost.withValues(alpha: 0.55)
            : SuzuColors.border;
    final fg = isAdd
        ? SuzuColors.moonGold
        : active
            ? SuzuColors.textPrimary
            : SuzuColors.textSecondary;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Ink(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (dotColor != null) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
              ],
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 13.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: SuzuColors.surfaceHigh,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$count',
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: SuzuColors.textSecondary,
        ),
      ),
    );
  }
}

class _EmptyStateBox extends StatelessWidget {
  const _EmptyStateBox({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      decoration: BoxDecoration(
        color: SuzuColors.surface.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: SuzuColors.border),
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: SuzuColors.textSecondary,
          fontSize: 14,
        ),
      ),
    );
  }
}

class _SuzuItemCard extends StatelessWidget {
  const _SuzuItemCard({
    required this.item,
    required this.game,
    required this.showGameBadge,
    required this.rules,
    required this.nowUtc,
    required this.onToggle,
    required this.onEdit,
    required this.onOpenUrl,
    required this.onCopyCode,
  });

  final SuzuItem item;
  final Game? game;
  final bool showGameBadge;
  final Map<String, ResetRule> rules;
  final DateTime nowUtc;
  final VoidCallback onToggle;
  final VoidCallback onEdit;
  final Future<void> Function(String url) onOpenUrl;
  final Future<void> Function(String code) onCopyCode;

  @override
  Widget build(BuildContext context) {
    final eff = ResetEngine.effectiveCount(item, rules, nowUtc);
    final isDone = eff >= item.targetCount;
    final isEvent = item.kind == ItemKind.event;
    final isUpcoming = ResetEngine.isEventUpcoming(item, nowUtc);
    final urgency = ResetEngine.eventUrgency(item, nowUtc);
    final remaining = ResetEngine.eventRemaining(item, nowUtc);
    final actionUrl = ResetEngine.resolveActionUrl(item);
    final code = (item.promoCode ?? '').trim();

    Color? eventAccent;
    bool isCriticalLive = false;
    if (isEvent) {
      if (isUpcoming) {
        eventAccent = SuzuColors.upcoming;
      } else if (urgency == UrgencyTier.critical) {
        eventAccent = SuzuColors.critical;
        isCriticalLive = true;
      } else if (urgency == UrgencyTier.soon) {
        eventAccent = SuzuColors.soon;
      } else {
        eventAccent = SuzuColors.moonGold;
      }
    }

    final metaWidgets = <Widget>[];

    if (showGameBadge && game != null) {
      metaWidgets.add(
        _MetaBadge(
          label: game!.shortName,
          dotColor: SuzuColors.parseHex(game!.accentColor),
        ),
      );
    }

    if (isEvent) {
      if (isUpcoming && item.startsAtUtc != null) {
        final untilStart = item.startsAtUtc!.toUtc().difference(nowUtc);
        metaWidgets.add(
          _MetaBadge(
            label: 'UPCOMING • Starts in ${ResetEngine.formatDurationShort(untilStart)}',
            bgColor: SuzuColors.upcoming.withValues(alpha: 0.16),
            borderColor: SuzuColors.upcoming.withValues(alpha: 0.38),
            textColor: SuzuColors.upcoming,
          ),
        );
      } else if (remaining != null) {
        final (bg, border, fg, text) = switch (urgency) {
          UrgencyTier.critical => (
              SuzuColors.critical.withValues(alpha: 0.18),
              SuzuColors.critical.withValues(alpha: 0.38),
              SuzuColors.critical,
              'Ends in ${ResetEngine.formatDurationShort(remaining)}!',
            ),
          UrgencyTier.soon => (
              SuzuColors.soon.withValues(alpha: 0.16),
              SuzuColors.soon.withValues(alpha: 0.35),
              SuzuColors.soon,
              '${ResetEngine.formatDurationShort(remaining)} left',
            ),
          UrgencyTier.normal => (
              SuzuColors.moonGold.withValues(alpha: 0.12),
              SuzuColors.moonGold.withValues(alpha: 0.26),
              SuzuColors.moonGold,
              '${ResetEngine.formatDurationShort(remaining)} left',
            ),
        };
        metaWidgets.add(
          _MetaBadge(
            label: text,
            bgColor: bg,
            borderColor: border,
            textColor: fg,
          ),
        );
      }
      if (item.eventMode == EventMode.dailyDuringEvent) {
        metaWidgets.add(const _MetaBadge(label: 'Daily'));
      }
    } else if (item.resetRuleId != null && rules[item.resetRuleId!] != null) {
      final rule = rules[item.resetRuleId!]!;
      final win = ResetEngine.computeResetWindow(rule, nowUtc);
      final cadenceLabel =
          rule.cadence == ResetCadence.weekly ? 'Weekly' : 'Daily';
      metaWidgets.add(
        _MetaBadge(
          label: '$cadenceLabel • ${ResetEngine.formatDurationShort(win.remainingFrom(nowUtc))}',
        ),
      );
    }

    final auto = item.automationStatus;
    if (auto != null &&
        auto.state.isNotEmpty &&
        auto.state != 'idle' &&
        auto.state != 'ok') {
      final msg =
          (auto.message != null && auto.message!.isNotEmpty) ? auto.message! : auto.state;
      metaWidgets.add(
        _MetaBadge(
          label: '⚠ $msg',
          bgColor: SuzuColors.critical.withValues(alpha: 0.16),
          borderColor: SuzuColors.critical.withValues(alpha: 0.35),
          textColor: SuzuColors.critical,
        ),
      );
    }

    if (code.isNotEmpty && actionUrl != null) {
      metaWidgets.add(
        _ActionPill(
          label: 'Redeem $code ↗',
          bgColor: SuzuColors.moonGold.withValues(alpha: 0.15),
          borderColor: SuzuColors.moonGold.withValues(alpha: 0.45),
          textColor: SuzuColors.moonGold,
          onTap: () => onOpenUrl(actionUrl),
        ),
      );
      metaWidgets.add(
        _ActionPill(
          label: 'Copy',
          bgColor: Colors.transparent,
          borderColor: SuzuColors.border,
          textColor: SuzuColors.textSecondary,
          onTap: () => onCopyCode(code),
        ),
      );
    } else if (code.isNotEmpty) {
      metaWidgets.add(
        _ActionPill(
          label: 'Copy $code',
          bgColor: SuzuColors.moonGold.withValues(alpha: 0.15),
          borderColor: SuzuColors.moonGold.withValues(alpha: 0.45),
          textColor: SuzuColors.moonGold,
          onTap: () => onCopyCode(code),
        ),
      );
    } else if (actionUrl != null) {
      metaWidgets.add(
        _ActionPill(
          label: 'Open ↗',
          bgColor: SuzuColors.frost.withValues(alpha: 0.12),
          borderColor: SuzuColors.frost.withValues(alpha: 0.35),
          textColor: SuzuColors.frost,
          onTap: () => onOpenUrl(actionUrl),
        ),
      );
    }

    return Opacity(
      opacity: isDone ? 0.62 : (isUpcoming ? 0.92 : 1.0),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: SuzuColors.border),
          color: isDone
              ? SuzuColors.surface.withValues(alpha: 0.72)
              : SuzuColors.surface,
          gradient: isCriticalLive && !isDone
              ? LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  stops: const [0.0, 0.45],
                  colors: [
                    SuzuColors.critical.withValues(alpha: 0.10),
                    SuzuColors.surface,
                  ],
                )
              : null,
          boxShadow: const [
            BoxShadow(
              color: Color(0x52040812),
              blurRadius: 20,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(15),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (eventAccent != null)
                  Container(width: 3, color: eventAccent),
                Expanded(
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: onToggle,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(13, 12, 10, 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildLeftControl(eff, isDone),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Padding(
                                          padding:
                                              const EdgeInsets.only(top: 3),
                                          child: Text(
                                            item.title,
                                            style: TextStyle(
                                              fontSize: 15.5,
                                              fontWeight: FontWeight.w600,
                                              height: 1.3,
                                              color: isDone
                                                  ? SuzuColors.textSecondary
                                                  : SuzuColors.textPrimary,
                                              decoration: isDone
                                                  ? TextDecoration.lineThrough
                                                  : null,
                                            ),
                                          ),
                                        ),
                                      ),
                                      SizedBox(
                                        width: 30,
                                        height: 30,
                                        child: IconButton(
                                          padding: EdgeInsets.zero,
                                          tooltip: 'Edit',
                                          iconSize: 16,
                                          color: SuzuColors.textSecondary,
                                          onPressed: onEdit,
                                          icon: const Icon(Icons.edit_outlined),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (item.subtitle != null &&
                                      item.subtitle!.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      item.subtitle!,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: SuzuColors.textSecondary,
                                        height: 1.35,
                                      ),
                                    ),
                                  ],
                                  if (metaWidgets.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: metaWidgets,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLeftControl(int eff, bool isDone) {
    if (item.targetCount > 1) {
      return Container(
        constraints: const BoxConstraints(minWidth: 52, minHeight: 34),
        margin: const EdgeInsets.only(top: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: isDone
              ? SuzuColors.ok.withValues(alpha: 0.20)
              : SuzuColors.frost.withValues(alpha: 0.12),
          border: Border.all(
            color: isDone
                ? SuzuColors.ok
                : SuzuColors.frost.withValues(alpha: 0.45),
          ),
        ),
        child: Text(
          '$eff/${item.targetCount}',
          style: TextStyle(
            color: isDone ? SuzuColors.ok : SuzuColors.frost,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    }

    return Container(
      width: 34,
      height: 34,
      margin: const EdgeInsets.only(top: 2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isDone
            ? SuzuColors.ok.withValues(alpha: 0.20)
            : SuzuColors.bg.withValues(alpha: 0.55),
        border: Border.all(
          width: 2,
          color: isDone
              ? SuzuColors.ok
              : SuzuColors.frost.withValues(alpha: 0.45),
        ),
      ),
      child: isDone
          ? const Icon(Icons.check_rounded, size: 18, color: SuzuColors.ok)
          : null,
    );
  }
}

class _MetaBadge extends StatelessWidget {
  const _MetaBadge({
    required this.label,
    this.dotColor,
    this.bgColor = SuzuColors.surfaceHigh,
    this.borderColor,
    this.textColor = SuzuColors.textSecondary,
  });

  final String label;
  final Color? dotColor;
  final Color bgColor;
  final Color? borderColor;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(999),
        border: borderColor != null ? Border.all(color: borderColor!) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dotColor != null) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.label,
    required this.bgColor,
    required this.borderColor,
    required this.textColor,
    required this.onTap,
  });

  final String label;
  final Color bgColor;
  final Color borderColor;
  final Color textColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: borderColor),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
        ),
      ),
    );
  }
}

class _AutomationAlertBanner extends StatelessWidget {
  const _AutomationAlertBanner({
    required this.items,
    required this.onOpenUrl,
  });

  final List<SuzuItem> items;
  final Future<void> Function(String url) onOpenUrl;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: SuzuColors.critical.withValues(alpha: 0.12),
        border: Border.all(
          color: SuzuColors.critical.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Divider(
                  height: 1,
                  color: SuzuColors.critical.withValues(alpha: 0.25),
                ),
              ),
            _buildRow(items[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildRow(SuzuItem item) {
    final auto = item.automationStatus!;
    final detail = (auto.message != null && auto.message!.isNotEmpty)
        ? auto.message!
        : auto.state;
    final url = ResetEngine.resolveActionUrl(item);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const Icon(
          Icons.warning_amber_rounded,
          color: SuzuColors.critical,
          size: 20,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.title,
                style: const TextStyle(
                  color: SuzuColors.textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                detail,
                style: const TextStyle(
                  color: SuzuColors.critical,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        if (url != null) ...[
          const SizedBox(width: 8),
          _ActionPill(
            label: 'Open ↗',
            bgColor: SuzuColors.critical.withValues(alpha: 0.18),
            borderColor: SuzuColors.critical.withValues(alpha: 0.50),
            textColor: SuzuColors.critical,
            onTap: () => onOpenUrl(url),
          ),
        ],
      ],
    );
  }
}
