import 'dart:convert';

import 'package:flutter/services.dart';

class StoredSuzuState {
  const StoredSuzuState({
    this.serverUrl,
    this.apiToken,
    this.snapshotJson,
    this.dirtyItemIds = const [],
  });

  final String? serverUrl;
  final String? apiToken;
  final String? snapshotJson;
  final List<String> dirtyItemIds;
}

abstract class SuzuStorage {
  Future<StoredSuzuState> readState();
  Future<void> writeState({
    required String serverUrl,
    required String apiToken,
    required String snapshotJson,
    List<String> dirtyItemIds = const [],
  });
  Future<void> refreshWidget();
  Future<bool> openUrl(String url);
}

class AndroidSuzuStorage implements SuzuStorage {
  AndroidSuzuStorage({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('dev.hikaritenchi.suzu/bridge');

  final MethodChannel _channel;
  String? _memUrl;
  String? _memToken;
  String? _memSnapshot;
  List<String> _memDirtyIds = const [];

  static List<String> _decodeDirtyIds(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<String>()
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {
      // Ignore malformed stored JSON.
    }
    return const [];
  }

  @override
  Future<StoredSuzuState> readState() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('readState');
      if (raw != null) {
        return StoredSuzuState(
          serverUrl: raw['serverUrl'] as String?,
          apiToken: raw['apiToken'] as String?,
          snapshotJson: raw['snapshotJson'] as String?,
          dirtyItemIds: _decodeDirtyIds(raw['dirtyIdsJson'] as String?),
        );
      }
    } on MissingPluginException {
      // Non-Android / test environment fallback.
    } on PlatformException {
      // Fall back to in-memory cache.
    }
    return StoredSuzuState(
      serverUrl: _memUrl,
      apiToken: _memToken,
      snapshotJson: _memSnapshot,
      dirtyItemIds: _memDirtyIds,
    );
  }

  @override
  Future<void> writeState({
    required String serverUrl,
    required String apiToken,
    required String snapshotJson,
    List<String> dirtyItemIds = const [],
  }) async {
    _memUrl = serverUrl;
    _memToken = apiToken;
    _memSnapshot = snapshotJson;
    _memDirtyIds = List<String>.unmodifiable(dirtyItemIds);
    try {
      await _channel.invokeMethod<void>('writeState', {
        'serverUrl': serverUrl,
        'apiToken': apiToken,
        'snapshotJson': snapshotJson,
        'dirtyIdsJson': jsonEncode(dirtyItemIds),
      });
    } on MissingPluginException {
      // No-op outside Android.
    } on PlatformException {
      // Keep memory copy updated.
    }
  }

  @override
  Future<void> refreshWidget() async {
    try {
      await _channel.invokeMethod<void>('refreshWidget');
    } on MissingPluginException {
      // No-op outside Android.
    } on PlatformException {
      // No-op on error.
    }
  }

  @override
  Future<bool> openUrl(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('openUrl', {'url': trimmed});
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

class MemorySuzuStorage implements SuzuStorage {
  MemorySuzuStorage({
    this.serverUrl,
    this.apiToken,
    this.snapshotJson,
    List<String> dirtyItemIds = const [],
  }) : dirtyItemIds = List<String>.from(dirtyItemIds);

  String? serverUrl;
  String? apiToken;
  String? snapshotJson;
  List<String> dirtyItemIds;
  int refreshCount = 0;
  String? lastOpenedUrl;

  @override
  Future<StoredSuzuState> readState() async => StoredSuzuState(
        serverUrl: serverUrl,
        apiToken: apiToken,
        snapshotJson: snapshotJson,
        dirtyItemIds: List<String>.unmodifiable(dirtyItemIds),
      );

  @override
  Future<void> writeState({
    required String serverUrl,
    required String apiToken,
    required String snapshotJson,
    List<String> dirtyItemIds = const [],
  }) async {
    this.serverUrl = serverUrl;
    this.apiToken = apiToken;
    this.snapshotJson = snapshotJson;
    this.dirtyItemIds = List<String>.from(dirtyItemIds);
    refreshCount++;
  }

  @override
  Future<void> refreshWidget() async {
    refreshCount++;
  }

  @override
  Future<bool> openUrl(String url) async {
    lastOpenedUrl = url;
    return true;
  }
}
