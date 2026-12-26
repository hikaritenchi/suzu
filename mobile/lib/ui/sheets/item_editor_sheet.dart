import 'package:flutter/material.dart';

import '../../models/suzu_models.dart';
import '../../services/suzu_controller.dart';
import '../theme/suzu_theme.dart';

class ItemEditorSheet extends StatefulWidget {
  const ItemEditorSheet({
    super.key,
    required this.controller,
    this.existing,
    this.initialKind = ItemKind.event,
  });

  final SuzuController controller;
  final SuzuItem? existing;
  final ItemKind initialKind;

  @override
  State<ItemEditorSheet> createState() => _ItemEditorSheetState();
}

class _ItemEditorSheetState extends State<ItemEditorSheet> {
  late ItemKind _kind;
  late EventMode _eventMode;
  late String _gameId;
  late String _resetRuleId;
  late int _targetCount;
  DateTime? _endsAtUtc;

  late final TextEditingController _titleCtrl;
  late final TextEditingController _subtitleCtrl;
  late final TextEditingController _promoCtrl;
  late final TextEditingController _urlCtrl;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    final games = widget.controller.visibleGames;
    final rules = widget.controller.snapshot.resetRules;

    _kind = e?.kind ?? widget.initialKind;
    _eventMode = e?.eventMode ?? EventMode.oneTime;
    _gameId = e?.gameId ??
        widget.controller.selectedGameId ??
        (games.isNotEmpty ? games.first.id : 'petit-planet');
    final gameDefaultRule = widget.controller.gamesById[_gameId]?.defaultResetRuleId;
    _resetRuleId = e?.resetRuleId ??
        gameDefaultRule ??
        (rules.isNotEmpty ? rules.first.id : 'petit-na-daily');
    _targetCount = e?.targetCount ?? 1;
    _endsAtUtc = e?.endsAtUtc ??
        (_kind == ItemKind.event
            ? widget.controller.nowUtc.add(const Duration(days: 7))
            : null);

    _titleCtrl = TextEditingController(text: e?.title ?? '');
    _subtitleCtrl = TextEditingController(text: e?.subtitle ?? '');
    _promoCtrl = TextEditingController(text: e?.promoCode ?? '');
    _urlCtrl = TextEditingController(text: e?.externalUrl ?? '');
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _subtitleCtrl.dispose();
    _promoCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickCustomDeadline() async {
    final initialLocal = (_endsAtUtc ?? widget.controller.nowUtc.add(const Duration(days: 3))).toLocal();
    final date = await showDatePicker(
      context: context,
      initialDate: initialLocal,
      firstDate: DateTime(2025),
      lastDate: DateTime(2035),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initialLocal),
    );
    if (!mounted) return;
    final pickedLocal = DateTime(
      date.year,
      date.month,
      date.day,
      time?.hour ?? 23,
      time?.minute ?? 59,
    );
    setState(() => _endsAtUtc = pickedLocal.toUtc());
  }

  void _setDeadlinePreset(Duration delta) {
    setState(() => _endsAtUtc = widget.controller.nowUtc.add(delta));
  }

  Future<void> _save() async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) return;

    final subtitle = _subtitleCtrl.text.trim();
    final promo = _promoCtrl.text.trim();
    final url = _urlCtrl.text.trim();
    final now = widget.controller.nowUtc;
    final existing = widget.existing;

    final needsResetRule =
        _kind == ItemKind.routine || _eventMode == EventMode.dailyDuringEvent;

    final item = existing != null
        ? existing.copyWith(
            gameId: _gameId,
            kind: _kind,
            eventMode: _kind == ItemKind.event ? _eventMode : null,
            title: title,
            subtitle: subtitle.isEmpty ? null : subtitle,
            promoCode: _kind == ItemKind.event && promo.isNotEmpty ? promo : null,
            externalUrl: url.isEmpty ? null : url,
            resetRuleId: needsResetRule ? _resetRuleId : null,
            targetCount: _targetCount,
            endsAtUtc: _kind == ItemKind.event ? _endsAtUtc : null,
            updatedAtUtc: now,
          )
        : SuzuItem(
            id: 'item-${now.millisecondsSinceEpoch}',
            gameId: _gameId,
            kind: _kind,
            eventMode: _kind == ItemKind.event ? _eventMode : null,
            title: title,
            subtitle: subtitle.isEmpty ? null : subtitle,
            promoCode: _kind == ItemKind.event && promo.isNotEmpty ? promo : null,
            externalUrl: url.isEmpty ? null : url,
            resetRuleId: needsResetRule ? _resetRuleId : null,
            targetCount: _targetCount,
            endsAtUtc: _kind == ItemKind.event ? _endsAtUtc : null,
            source: 'manual',
            sortOrder: widget.controller.snapshot.items.length * 10 + 100,
            updatedAtUtc: now,
          );

    await widget.controller.saveItem(item, isNew: !_isEditing);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final games = widget.controller.visibleGames;
    final rules = widget.controller.snapshot.resetRules;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  _isEditing ? 'Edit Item' : 'Add to Suzu',
                  style: Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SegmentedButton<ItemKind>(
              segments: const [
                ButtonSegment(
                  value: ItemKind.event,
                  icon: Icon(Icons.bolt_rounded, size: 18),
                  label: Text('Time-Limited Event'),
                ),
                ButtonSegment(
                  value: ItemKind.routine,
                  icon: Icon(Icons.repeat_rounded, size: 18),
                  label: Text('Recurring Task'),
                ),
              ],
              selected: {_kind},
              onSelectionChanged: (selection) {
                final next = selection.first;
                setState(() {
                  _kind = next;
                  if (next == ItemKind.event && _endsAtUtc == null) {
                    _endsAtUtc = widget.controller.nowUtc.add(const Duration(days: 7));
                  }
                });
              },
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _titleCtrl,
              autofocus: !_isEditing,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: _kind == ItemKind.event ? 'Event or code title' : 'Task title',
                hintText: _kind == ItemKind.event
                    ? 'e.g. New Year Holiday Event'
                    : 'e.g. Water crops & flowers',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _subtitleCtrl,
              decoration: const InputDecoration(
                labelText: 'Note / reward (optional)',
              ),
            ),
            const SizedBox(height: 12),
            InputDecorator(
              decoration: const InputDecoration(labelText: 'Game'),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: games.any((g) => g.id == _gameId)
                      ? _gameId
                      : (games.isNotEmpty ? games.first.id : null),
                  isDense: true,
                  isExpanded: true,
                  items: games
                      .map((g) => DropdownMenuItem(value: g.id, child: Text(g.name)))
                      .toList(),
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      _gameId = value;
                      final defRule = widget.controller.gamesById[value]?.defaultResetRuleId;
                      if (defRule != null) _resetRuleId = defRule;
                    });
                  },
                ),
              ),
            ),
            if (_kind == ItemKind.event) ...[
              const SizedBox(height: 12),
              SegmentedButton<EventMode>(
                segments: const [
                  ButtonSegment(
                    value: EventMode.oneTime,
                    label: Text('One-time'),
                  ),
                  ButtonSegment(
                    value: EventMode.dailyDuringEvent,
                    label: Text('Daily until end'),
                  ),
                ],
                selected: {_eventMode},
                onSelectionChanged: (s) => setState(() => _eventMode = s.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _promoCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Redeem / promo code (optional)',
                  hintText: 'e.g. PEPXMAS1225',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Ends at: ${_endsAtUtc != null ? _formatLocalDateTime(_endsAtUtc!) : 'No deadline'}',
                style: const TextStyle(color: SuzuColors.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionChip(
                    label: const Text('+24h'),
                    onPressed: () => _setDeadlinePreset(const Duration(hours: 24)),
                  ),
                  ActionChip(
                    label: const Text('+3d'),
                    onPressed: () => _setDeadlinePreset(const Duration(days: 3)),
                  ),
                  ActionChip(
                    label: const Text('+7d'),
                    onPressed: () => _setDeadlinePreset(const Duration(days: 7)),
                  ),
                  ActionChip(
                    label: const Text('+14d'),
                    onPressed: () => _setDeadlinePreset(const Duration(days: 14)),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.calendar_today, size: 15),
                    label: const Text('Pick date'),
                    onPressed: _pickCustomDeadline,
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: 'Link / redeem URL (optional)',
                hintText: _kind == ItemKind.event
                    ? 'Auto-filled for HoYo codes if blank'
                    : 'https://...',
              ),
            ),
            if (_kind == ItemKind.routine || _eventMode == EventMode.dailyDuringEvent) ...[
              const SizedBox(height: 12),
              InputDecorator(
                decoration: const InputDecoration(labelText: 'Reset clock'),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: rules.any((r) => r.id == _resetRuleId)
                        ? _resetRuleId
                        : (rules.isNotEmpty ? rules.first.id : null),
                    isDense: true,
                    isExpanded: true,
                    items: rules
                        .map((r) => DropdownMenuItem(value: r.id, child: Text(r.name)))
                        .toList(),
                    onChanged: (value) {
                      if (value != null) setState(() => _resetRuleId = value);
                    },
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('Target count (1 = checkbox):'),
                const Spacer(),
                IconButton(
                  onPressed: _targetCount > 1
                      ? () => setState(() => _targetCount--)
                      : null,
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                Text(
                  '$_targetCount',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                IconButton(
                  onPressed: _targetCount < 20
                      ? () => setState(() => _targetCount++)
                      : null,
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _save,
              child: Text(_isEditing ? 'Save Changes' : 'Add Item'),
            ),
          ],
        ),
      ),
    );
  }

  String _formatLocalDateTime(DateTime utc) {
    final l = utc.toLocal();
    final mo = l.month.toString().padLeft(2, '0');
    final d = l.day.toString().padLeft(2, '0');
    final h = l.hour.toString().padLeft(2, '0');
    final mi = l.minute.toString().padLeft(2, '0');
    return '${l.year}-$mo-$d $h:$mi local';
  }
}
