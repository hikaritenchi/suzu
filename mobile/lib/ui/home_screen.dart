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

class _SuzuHomeScreenState extends State<SuzuHomeScreen> with WidgetsBindingObserver {
  Timer? _clockTimer;

  SuzuController get _ctrl => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      _ctrl.tickClock();
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _ctrl.reloadFromStorageAndSync();
    }
  }

  void _openSettings() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: SuzuColors.surface,
      builder: (_) => SettingsSheet(controller: _ctrl),
    );
  }

  void _openAddItem({SuzuItem? existing, ItemKind initialKind = ItemKind.event}) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: SuzuColors.surface,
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
      builder: (_) => AddGameSheet(controller: _ctrl),
    );
  }

  Future<void> _copyCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied code $code to clipboard')),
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
        final completed = _ctrl.completedRoutines;

        final nextResetLabel = _computePrimaryResetCountdown(remaining, rules, now);

        return Scaffold(
          appBar: AppBar(
            titleSpacing: 16,
            title: const Row(
              children: [
                SuzuBellLogo(size: 30),
                SizedBox(width: 10),
                Text(
                  'Suzu',
                  style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.4),
                ),
              ],
            ),
            actions: [
              _SyncStatusChip(
                state: _ctrl.syncState,
                onTap: _openSettings,
              ),
              IconButton(
                tooltip: 'Refresh from server',
                onPressed: _ctrl.refreshFromServer,
                icon: const Icon(Icons.refresh_rounded),
              ),
              const SizedBox(width: 4),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _openAddItem(initialKind: ItemKind.event),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          body: RefreshIndicator(
            onRefresh: _ctrl.refreshFromServer,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  children: [
                    _buildGameFilterRow(),
                    const SizedBox(height: 16),
                    _buildSectionHeader(
                      icon: Icons.bolt_rounded,
                      iconColor: SuzuColors.moonGold,
                      title: 'Pinned Events',
                      trailing: '${_ctrl.uncompletedEventCount} active',
                    ),
                    const SizedBox(height: 8),
                    if (events.isEmpty)
                      _EmptyCard(
                        message: 'No active events. Tap + Add to pin a holiday event or code.',
                        onAction: () => _openAddItem(initialKind: ItemKind.event),
                        actionLabel: 'Add Event',
                      )
                    else
                      ...events.map((item) {
                        final actionUrl = ResetEngine.resolveActionUrl(item);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _EventCard(
                            item: item,
                            game: games[item.gameId],
                            rules: rules,
                            nowUtc: now,
                            onToggle: () => _ctrl.toggleItem(item.id),
                            onOpenUrl: actionUrl != null
                                ? () => _openExternalUrl(actionUrl)
                                : null,
                            onCopyCode: actionUrl == null &&
                                    item.promoCode != null &&
                                    item.promoCode!.isNotEmpty
                                ? () => _copyCode(item.promoCode!)
                                : null,
                            onEdit: () => _openAddItem(existing: item),
                            onDelete: () => _ctrl.deleteItem(item.id),
                          ),
                        );
                      }),
                    const SizedBox(height: 18),
                    _buildSectionHeader(
                      icon: Icons.nightlight_round,
                      iconColor: SuzuColors.frost,
                      title: 'Dailies & Weeklies',
                      trailing: nextResetLabel ?? '${remaining.length} left',
                    ),
                    const SizedBox(height: 8),
                    if (remaining.isEmpty)
                      const _EmptyCard(
                        message: 'All caught up until the next reset!',
                      )
                    else
                      ...remaining.map((item) {
                        final actionUrl = ResetEngine.resolveActionUrl(item);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _RoutineTile(
                            item: item,
                            game: games[item.gameId],
                            rules: rules,
                            nowUtc: now,
                            onTap: () => _ctrl.toggleItem(item.id),
                            onOpenUrl: actionUrl != null
                                ? () => _openExternalUrl(actionUrl)
                                : null,
                            onEdit: () => _openAddItem(existing: item),
                            onReset: () => _ctrl.performItemAction(item.id, 'reset'),
                            onDelete: () => _ctrl.deleteItem(item.id),
                          ),
                        );
                      }),
                    if (completed.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: _ctrl.toggleShowCompletedRoutines,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                          child: Row(
                            children: [
                              Icon(
                                _ctrl.showCompletedRoutines
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                                color: SuzuColors.textSecondary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Completed (${completed.length})',
                                style: const TextStyle(
                                  color: SuzuColors.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_ctrl.showCompletedRoutines)
                        ...completed.map((item) {
                          final actionUrl = ResetEngine.resolveActionUrl(item);
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _RoutineTile(
                              item: item,
                              game: games[item.gameId],
                              rules: rules,
                              nowUtc: now,
                              onTap: () => _ctrl.toggleItem(item.id),
                              onOpenUrl: actionUrl != null
                                  ? () => _openExternalUrl(actionUrl)
                                  : null,
                              onEdit: () => _openAddItem(existing: item),
                              onReset: () => _ctrl.performItemAction(item.id, 'reset'),
                              onDelete: () => _ctrl.deleteItem(item.id),
                            ),
                          );
                        }),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildGameFilterRow() {
    final games = _ctrl.visibleGames;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          FilterChip(
            label: const Text('All'),
            selected: _ctrl.selectedGameId == null,
            onSelected: (_) => _ctrl.selectGame(null),
          ),
          const SizedBox(width: 8),
          ...games.map((g) {
            final selected = _ctrl.selectedGameId == g.id;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilterChip(
                avatar: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: SuzuColors.parseHex(g.accentColor),
                    shape: BoxShape.circle,
                  ),
                ),
                label: Text(g.name),
                selected: selected,
                onSelected: (_) => _ctrl.selectGame(selected ? null : g.id),
              ),
            );
          }),
          ActionChip(
            avatar: const Icon(Icons.add, size: 16),
            label: const Text('Game'),
            onPressed: _openAddGame,
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String trailing,
  }) {
    return Row(
      children: [
        Icon(icon, size: 18, color: iconColor),
        const SizedBox(width: 6),
        Text(
          title,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
        ),
        const Spacer(),
        Text(
          trailing,
          style: const TextStyle(
            fontSize: 12,
            color: SuzuColors.textSecondary,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  String? _computePrimaryResetCountdown(
    List<SuzuItem> routines,
    Map<String, ResetRule> rules,
    DateTime now,
  ) {
    ResetRule? rule;
    if (_ctrl.selectedGameId != null) {
      final g = _ctrl.gamesById[_ctrl.selectedGameId!];
      if (g != null) rule = rules[g.defaultResetRuleId];
    }
    if (rule == null && routines.isNotEmpty) {
      final firstRuleId = routines.first.resetRuleId;
      if (firstRuleId != null) rule = rules[firstRuleId];
    }
    if (rule == null) return null;
    final win = ResetEngine.computeResetWindow(rule, now);
    final left = ResetEngine.formatDurationShort(win.remainingFrom(now));
    return '${routines.length} left • Resets in $left';
  }
}

class _SyncStatusChip extends StatelessWidget {
  const _SyncStatusChip({required this.state, required this.onTap});

  final SyncState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (state) {
      SyncState.synced => ('Synced', SuzuColors.ok),
      SyncState.syncing => ('Syncing…', SuzuColors.frost),
      SyncState.offline => ('Offline', SuzuColors.soon),
      SyncState.authError => ('Token?', SuzuColors.critical),
      SyncState.localPreview => ('Local', SuzuColors.moonGold),
    };

    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EventCard extends StatelessWidget {
  const _EventCard({
    required this.item,
    required this.game,
    required this.rules,
    required this.nowUtc,
    required this.onToggle,
    required this.onOpenUrl,
    required this.onCopyCode,
    required this.onEdit,
    required this.onDelete,
  });

  final SuzuItem item;
  final Game? game;
  final Map<String, ResetRule> rules;
  final DateTime nowUtc;
  final VoidCallback onToggle;
  final VoidCallback? onOpenUrl;
  final VoidCallback? onCopyCode;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final done = ResetEngine.isCompleted(item, rules, nowUtc);
    final upcoming = ResetEngine.isEventUpcoming(item, nowUtc);
    final urgency = ResetEngine.eventUrgency(item, nowUtc);
    final remaining = ResetEngine.eventRemaining(item, nowUtc);

    final badgeColor = upcoming
        ? SuzuColors.frost
        : switch (urgency) {
            UrgencyTier.critical => SuzuColors.critical,
            UrgencyTier.soon => SuzuColors.soon,
            UrgencyTier.normal => SuzuColors.frost,
          };

    final deadlineText = upcoming && item.startsAtUtc != null
        ? 'Starts in ${ResetEngine.formatDurationShort(item.startsAtUtc!.toUtc().difference(nowUtc))}'
        : remaining != null
            ? 'Ends in ${ResetEngine.formatDurationShort(remaining)}'
            : 'Active event';

    final modeLabel = upcoming
        ? 'UPCOMING'
        : item.eventMode == EventMode.dailyDuringEvent
            ? 'DAILY EVENT'
            : 'ONE-TIME';

    return Opacity(
      opacity: done ? 0.55 : 1.0,
      child: Card(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: done ? SuzuColors.border : badgeColor.withValues(alpha: 0.65),
            width: done ? 1 : 1.3,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '$modeLabel • $deadlineText',
                        style: TextStyle(
                          color: badgeColor,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (game != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        game!.shortName,
                        style: const TextStyle(
                          fontSize: 11,
                          color: SuzuColors.textSecondary,
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (onOpenUrl != null)
                  IconButton(
                    tooltip: 'Open link',
                    iconSize: 18,
                    onPressed: onOpenUrl,
                    icon: const Icon(Icons.open_in_new_rounded),
                  ),
                PopupMenuButton<String>(
                      iconSize: 18,
                      onSelected: (v) {
                        if (v == 'edit') onEdit();
                        if (v == 'delete') onDelete();
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'edit', child: Text('Edit')),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      done
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: done ? SuzuColors.ok : badgeColor,
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              decoration: done ? TextDecoration.lineThrough : null,
                            ),
                          ),
                          if (item.subtitle != null && item.subtitle!.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              item.subtitle!,
                              style: const TextStyle(
                                fontSize: 12,
                                color: SuzuColors.textSecondary,
                              ),
                            ),
                          ],
                          if (onOpenUrl != null) ...[
                            const SizedBox(height: 8),
                            ActionChip(
                              avatar: const Icon(Icons.open_in_new_rounded, size: 14),
                              label: Text(
                                item.promoCode != null && item.promoCode!.isNotEmpty
                                    ? 'Redeem ${item.promoCode}'
                                    : 'Open link',
                              ),
                              onPressed: onOpenUrl,
                              visualDensity: VisualDensity.compact,
                            ),
                          ] else if (item.promoCode != null &&
                              item.promoCode!.isNotEmpty &&
                              onCopyCode != null) ...[
                            const SizedBox(height: 8),
                            ActionChip(
                              avatar: const Icon(Icons.copy_rounded, size: 14),
                              label: Text('Copy ${item.promoCode}'),
                              onPressed: onCopyCode,
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoutineTile extends StatelessWidget {
  const _RoutineTile({
    required this.item,
    required this.game,
    required this.rules,
    required this.nowUtc,
    required this.onTap,
    required this.onOpenUrl,
    required this.onEdit,
    required this.onReset,
    required this.onDelete,
  });

  final SuzuItem item;
  final Game? game;
  final Map<String, ResetRule> rules;
  final DateTime nowUtc;
  final VoidCallback onTap;
  final VoidCallback? onOpenUrl;
  final VoidCallback onEdit;
  final VoidCallback onReset;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final eff = ResetEngine.effectiveCount(item, rules, nowUtc);
    final done = eff >= item.targetCount;
    final rule = item.resetRuleId != null ? rules[item.resetRuleId!] : null;
    final accent = game != null
        ? SuzuColors.parseHex(game!.accentColor)
        : SuzuColors.frost;

    String? resetHint;
    if (rule != null) {
      final win = ResetEngine.computeResetWindow(rule, nowUtc);
      resetHint =
          '${rule.cadence == ResetCadence.weekly ? 'Weekly' : 'Resets'} in ${ResetEngine.formatDurationShort(win.remainingFrom(nowUtc))}';
    }

    return Opacity(
      opacity: done ? 0.55 : 1.0,
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
            child: Row(
              children: [
                if (item.targetCount > 1)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: (done ? SuzuColors.ok : accent).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: (done ? SuzuColors.ok : accent).withValues(alpha: 0.5),
                      ),
                    ),
                    child: Text(
                      '$eff/${item.targetCount}',
                      style: TextStyle(
                        color: done ? SuzuColors.ok : accent,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  )
                else
                  Icon(
                    done
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: done ? SuzuColors.ok : accent,
                    size: 22,
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          decoration: done ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (item.subtitle != null && item.subtitle!.isNotEmpty)
                            item.subtitle!,
                          if (resetHint != null) resetHint,
                        ].join(' • '),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: SuzuColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onOpenUrl != null)
                  IconButton(
                    tooltip: 'Open link',
                    iconSize: 18,
                    onPressed: onOpenUrl,
                    icon: const Icon(Icons.open_in_new_rounded),
                  ),
                PopupMenuButton<String>(
                  iconSize: 18,
                  onSelected: (v) {
                    if (v == 'edit') onEdit();
                    if (v == 'reset') onReset();
                    if (v == 'delete') onDelete();
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Edit')),
                    PopupMenuItem(value: 'reset', child: Text('Reset progress')),
                    PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.message, this.onAction, this.actionLabel});

  final String message;
  final VoidCallback? onAction;
  final String? actionLabel;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Expanded(
              child: Text(
                message,
                style: const TextStyle(color: SuzuColors.textSecondary, fontSize: 13),
              ),
            ),
            if (onAction != null && actionLabel != null)
              TextButton(onPressed: onAction, child: Text(actionLabel!)),
          ],
        ),
      ),
    );
  }
}
