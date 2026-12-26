import 'package:flutter/material.dart';

import '../../models/suzu_models.dart';
import '../../services/suzu_controller.dart';
import '../theme/suzu_theme.dart';

class AddGameSheet extends StatefulWidget {
  const AddGameSheet({super.key, required this.controller});

  final SuzuController controller;

  @override
  State<AddGameSheet> createState() => _AddGameSheetState();
}

class _AddGameSheetState extends State<AddGameSheet> {
  final _nameCtrl = TextEditingController();
  final _shortCtrl = TextEditingController();
  String _accentHex = '#C4B5FD';
  late String _defaultRuleId;

  static const _swatches = [
    '#7DD3FC',
    '#FDE68A',
    '#C4B5FD',
    '#86EFAC',
    '#FDA4AF',
    '#FDBA74',
  ];

  static const _quickPresets = [
    ('Final Fantasy XIV', 'FFXIV', '#C4B5FD', 'ffxiv-daily'),
    ('Genshin Impact', 'Genshin', '#86EFAC', 'hoyo-na-daily'),
    ('Honkai: Star Rail', 'HSR', '#FDE68A', 'hoyo-na-daily'),
    ('Zenless Zone Zero', 'ZZZ', '#FDBA74', 'hoyo-na-daily'),
  ];

  @override
  void initState() {
    super.initState();
    final rules = widget.controller.snapshot.resetRules;
    _defaultRuleId = rules.isNotEmpty ? rules.first.id : 'hoyo-na-daily';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _shortCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    final shortName = _shortCtrl.text.trim().isEmpty
        ? (name.length > 8 ? name.substring(0, 8) : name)
        : _shortCtrl.text.trim();
    final slug = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    final game = Game(
      id: slug.isEmpty ? 'game-${DateTime.now().millisecondsSinceEpoch}' : slug,
      name: name,
      shortName: shortName,
      accentColor: _accentHex,
      defaultResetRuleId: _defaultRuleId,
      sortOrder: widget.controller.snapshot.games.length * 10,
    );
    await widget.controller.addGame(game);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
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
                  'Add Game',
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
            const SizedBox(height: 8),
            const Text(
              'Quick presets:',
              style: TextStyle(color: SuzuColors.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _quickPresets.map((preset) {
                return ActionChip(
                  label: Text(preset.$2),
                  onPressed: () {
                    setState(() {
                      _nameCtrl.text = preset.$1;
                      _shortCtrl.text = preset.$2;
                      _accentHex = preset.$3;
                      if (rules.any((r) => r.id == preset.$4)) {
                        _defaultRuleId = preset.$4;
                      }
                    });
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Game name'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _shortCtrl,
              decoration: const InputDecoration(
                labelText: 'Short badge label (for widget)',
                hintText: 'e.g. FFXIV',
              ),
            ),
            const SizedBox(height: 12),
            InputDecorator(
              decoration: const InputDecoration(labelText: 'Default daily reset clock'),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: rules.any((r) => r.id == _defaultRuleId)
                      ? _defaultRuleId
                      : (rules.isNotEmpty ? rules.first.id : null),
                  isDense: true,
                  isExpanded: true,
                  items: rules
                      .map((r) => DropdownMenuItem(value: r.id, child: Text(r.name)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _defaultRuleId = v);
                  },
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              children: _swatches.map((hex) {
                final selected = hex == _accentHex;
                final color = SuzuColors.parseHex(hex);
                return GestureDetector(
                  onTap: () => setState(() => _accentHex = hex),
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: selected
                          ? Border.all(color: Colors.white, width: 2.5)
                          : null,
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: _submit,
              child: const Text('Add Game'),
            ),
          ],
        ),
      ),
    );
  }
}
