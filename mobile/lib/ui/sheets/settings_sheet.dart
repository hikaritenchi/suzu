import 'package:flutter/material.dart';

import '../../services/suzu_controller.dart';
import '../theme/suzu_theme.dart';

class SettingsSheet extends StatefulWidget {
  const SettingsSheet({super.key, required this.controller});

  final SuzuController controller;

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _tokenCtrl;
  bool _obscureToken = true;
  bool _busy = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: widget.controller.serverUrl);
    _tokenCtrl = TextEditingController(text: widget.controller.apiToken);
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _pull() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    final msg = await widget.controller.testAndPullFromServer(
      serverUrl: _urlCtrl.text,
      apiToken: _tokenCtrl.text,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _statusMessage = msg;
    });
  }

  Future<void> _push() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    final msg = await widget.controller.pushLocalSnapshotToServer(
      serverUrl: _urlCtrl.text,
      apiToken: _tokenCtrl.text,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _statusMessage = msg;
    });
  }

  @override
  Widget build(BuildContext context) {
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
                  'Server Sync & Widget',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: SuzuColors.moonGold,
                      ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const Text(
              'Paste your Suzu server URL (e.g. Tailscale Funnel or HTTPS host) and SUZU_TOKEN. '
              'Leave token blank to stay in Local Preview mode.',
              style: TextStyle(color: SuzuColors.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Server URL',
                hintText: 'https://your-host.ts.net/suzu',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _tokenCtrl,
              obscureText: _obscureToken,
              decoration: InputDecoration(
                labelText: 'SUZU_TOKEN',
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _obscureToken = !_obscureToken),
                  icon: Icon(_obscureToken ? Icons.visibility : Icons.visibility_off),
                ),
              ),
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: SuzuColors.surfaceHigh,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: SuzuColors.border),
                ),
                child: Text(_statusMessage!, style: const TextStyle(fontSize: 13)),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _pull,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_download_outlined),
              label: const Text('Save & Sync'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _push,
              icon: const Icon(Icons.cloud_upload_outlined),
              label: const Text('Push Local Edits'),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _busy
                  ? null
                  : () async {
                      await widget.controller.forceRefreshWidget();
                      if (!mounted) return;
                      setState(() {
                        _statusMessage = 'Home-screen widget refresh requested.';
                      });
                    },
              icon: const Icon(Icons.widgets_outlined),
              label: const Text('Refresh Android Home Widget'),
            ),
          ],
        ),
      ),
    );
  }
}
