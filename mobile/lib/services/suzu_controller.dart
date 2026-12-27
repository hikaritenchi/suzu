import 'package:flutter/foundation.dart';

import '../data/seed_data.dart';
import '../logic/reset_engine.dart';
import '../models/suzu_models.dart';
import 'suzu_api_client.dart';
import 'suzu_storage.dart';

enum SyncState { localPreview, syncing, synced, offline, authError }

typedef SuzuApiClientFactory = SuzuApiClient Function(
  String baseUrl,
  String apiToken,
);

class SuzuController extends ChangeNotifier {
  SuzuController({
    SuzuStorage? storage,
    DateTime Function()? nowProvider,
    SuzuSnapshot? initialSnapshot,
    SuzuApiClientFactory? apiClientFactory,
  })  : _storage = storage ?? AndroidSuzuStorage(),
        _nowProvider = nowProvider ?? (() => DateTime.now().toUtc()),
        _apiClientFactory = apiClientFactory ?? _defaultClientFactory {
    _snapshot = initialSnapshot ?? buildStarterSnapshot(nowUtc: _nowProvider());
  }

  static const String defaultServerUrl = String.fromEnvironment(
    'SUZU_SERVER_URL',
    defaultValue: '',
  );

  static SuzuApiClient _defaultClientFactory(String baseUrl, String apiToken) =>
      SuzuApiClient(baseUrl: baseUrl, apiToken: apiToken);

  final SuzuStorage _storage;
  final DateTime Function() _nowProvider;
  final SuzuApiClientFactory _apiClientFactory;

  String _serverUrl = defaultServerUrl;
  String _apiToken = '';
  late SuzuSnapshot _snapshot;
  final Set<String> _dirtyItemIds = <String>{};
  String? _selectedGameId;
  bool _showCompletedRoutines = false;
  SyncState _syncState = SyncState.localPreview;
  DateTime? _lastSyncedAtLocal;

  String get serverUrl => _serverUrl;
  String get apiToken => _apiToken;
  SuzuSnapshot get snapshot => _snapshot;
  Set<String> get dirtyItemIds => Set<String>.unmodifiable(_dirtyItemIds);
  String? get selectedGameId => _selectedGameId;
  bool get showCompletedRoutines => _showCompletedRoutines;
  bool get showCompleted => _showCompletedRoutines;
  SyncState get syncState => _syncState;
  DateTime? get lastSyncedAtLocal => _lastSyncedAtLocal;
  DateTime get nowUtc => _nowProvider().toUtc();

  bool get hasServerAuth => _serverUrl.trim().isNotEmpty && _apiToken.trim().isNotEmpty;

  Map<String, ResetRule> get rulesById => _snapshot.rulesById;
  Map<String, Game> get gamesById => _snapshot.gamesById;

  List<Game> get visibleGames {
    final list = _snapshot.games.where((g) => !g.archived).toList();
    list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return list;
  }

  List<SuzuItem> get automationAlertItems {
    final list = _snapshot.items.where((item) {
      if (item.archived) return false;
      final state = item.automationStatus?.state.trim() ?? '';
      return state.isNotEmpty && state != 'idle' && state != 'ok';
    }).toList();
    list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return list;
  }

  List<SuzuItem> get activeEvents {
    final now = nowUtc;
    final rules = rulesById;
    final list = _snapshot.items.where((item) {
      if (item.archived || item.kind != ItemKind.event) return false;
      if (_selectedGameId != null && item.gameId != _selectedGameId) return false;
      if (ResetEngine.isEventExpired(item, now)) return false;
      if (ResetEngine.isCompleted(item, rules, now)) return false;
      return true;
    }).toList();
    list.sort((a, b) => ResetEngine.compareEvents(a, b, rules, now));
    return list;
  }

  int get uncompletedEventCount {
    final now = nowUtc;
    final rules = rulesById;
    return activeEvents
        .where(
          (e) =>
              !ResetEngine.isCompleted(e, rules, now) &&
              !ResetEngine.isEventUpcoming(e, now),
        )
        .length;
  }

  List<SuzuItem> get remainingRoutines {
    final now = nowUtc;
    final rules = rulesById;
    final list = _snapshot.items.where((item) {
      if (item.archived || item.kind != ItemKind.routine) return false;
      if (_selectedGameId != null && item.gameId != _selectedGameId) return false;
      return !ResetEngine.isCompleted(item, rules, now);
    }).toList();
    list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return list;
  }

  List<SuzuItem> get completedRoutines {
    final now = nowUtc;
    final rules = rulesById;
    final list = _snapshot.items.where((item) {
      if (item.archived || item.kind != ItemKind.routine) return false;
      if (_selectedGameId != null && item.gameId != _selectedGameId) return false;
      return ResetEngine.isCompleted(item, rules, now);
    }).toList();
    list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return list;
  }

  List<SuzuItem> get completedItems {
    final now = nowUtc;
    final rules = rulesById;
    final list = _snapshot.items.where((item) {
      if (item.archived) return false;
      if (_selectedGameId != null && item.gameId != _selectedGameId) return false;
      if (item.kind == ItemKind.event && ResetEngine.isEventExpired(item, now)) {
        return false;
      }
      return ResetEngine.isCompleted(item, rules, now);
    }).toList();
    list.sort((a, b) {
      if (a.kind != b.kind) {
        return a.kind == ItemKind.event ? -1 : 1;
      }
      return a.sortOrder.compareTo(b.sortOrder);
    });
    return list;
  }

  Future<void> initialize() async {
    await _loadFromStorage();
    if (hasServerAuth) {
      await refreshFromServer();
    } else {
      await _persistLocal();
    }
  }

  Future<void> reloadFromStorageAndSync() async {
    await _loadFromStorage();
    if (hasServerAuth) {
      await refreshFromServer();
    }
  }

  Future<void> _loadFromStorage() async {
    final stored = await _storage.readState();
    if (stored.serverUrl != null && stored.serverUrl!.trim().isNotEmpty) {
      _serverUrl = SuzuApiClient.normalizeBaseUrl(stored.serverUrl!);
    }
    if (stored.apiToken != null) {
      _apiToken = stored.apiToken!.trim();
    }
    final parsed = SuzuSnapshot.tryParseJsonString(stored.snapshotJson);
    if (parsed != null && parsed.games.isNotEmpty) {
      _snapshot = parsed;
    }
    _dirtyItemIds
      ..clear()
      ..addAll(stored.dirtyItemIds);
    _syncState = hasServerAuth ? SyncState.synced : SyncState.localPreview;
    notifyListeners();
  }

  Future<void> _persistLocal() async {
    await _storage.writeState(
      serverUrl: _serverUrl,
      apiToken: _apiToken,
      snapshotJson: _snapshot.toJsonString(),
      dirtyItemIds: _dirtyItemIds.toList(growable: false),
    );
  }

  SuzuSnapshot _mergePreservingDirty(SuzuSnapshot remote) {
    if (_dirtyItemIds.isEmpty) return remote;

    final localById = <String, SuzuItem>{
      for (final item in _snapshot.items) item.id: item,
    };
    final seenRemoteIds = <String>{};
    final mergedItems = <SuzuItem>[];

    for (final remoteItem in remote.items) {
      seenRemoteIds.add(remoteItem.id);
      final local = localById[remoteItem.id];
      if (_dirtyItemIds.contains(remoteItem.id) &&
          local != null &&
          !remoteItem.updatedAtUtc.isAfter(local.updatedAtUtc)) {
        mergedItems.add(local);
      } else {
        mergedItems.add(remoteItem);
      }
    }

    for (final dirtyId in _dirtyItemIds) {
      if (!seenRemoteIds.contains(dirtyId)) {
        final local = localById[dirtyId];
        if (local != null) {
          mergedItems.add(local);
        }
      }
    }

    return remote.copyWith(items: mergedItems);
  }

  void tickClock() => notifyListeners();

  void selectGame(String? gameId) {
    _selectedGameId = gameId;
    notifyListeners();
  }

  void toggleShowCompletedRoutines() {
    _showCompletedRoutines = !_showCompletedRoutines;
    notifyListeners();
  }

  Future<bool> openUrl(String url) => _storage.openUrl(url);

  Future<void> toggleItem(String id) => performItemAction(id, 'toggle');

  Future<void> performItemAction(String id, String action) async {
    final idx = _snapshot.items.indexWhere((i) => i.id == id);
    if (idx < 0) return;

    final updated = ResetEngine.applyLocalAction(
      _snapshot.items[idx],
      action,
      rulesById,
      nowUtc,
    );
    final nextItems = List<SuzuItem>.from(_snapshot.items)..[idx] = updated;
    _snapshot = _snapshot.copyWith(items: nextItems, serverTimeUtc: nowUtc);
    _dirtyItemIds.add(id);
    notifyListeners();
    await _persistLocal();

    if (!hasServerAuth) return;
    final client = _apiClientFactory(_serverUrl, _apiToken);
    try {
      final serverItem = await client.performItemAction(id, action);
      final currentIdx = _snapshot.items.indexWhere((i) => i.id == id);
      if (currentIdx >= 0) {
        final merged = List<SuzuItem>.from(_snapshot.items)..[currentIdx] = serverItem;
        _snapshot = _snapshot.copyWith(items: merged, serverTimeUtc: nowUtc);
      }
      _dirtyItemIds.remove(id);
      _syncState = SyncState.synced;
      _lastSyncedAtLocal = DateTime.now();
      notifyListeners();
      await _persistLocal();
    } on SuzuApiException catch (e) {
      _syncState = e.isUnauthorized ? SyncState.authError : SyncState.offline;
      notifyListeners();
    } catch (_) {
      _syncState = SyncState.offline;
      notifyListeners();
    } finally {
      client.close();
    }
  }

  Future<void> saveItem(SuzuItem item, {required bool isNew}) async {
    final nextItems = List<SuzuItem>.from(_snapshot.items);
    if (isNew) {
      nextItems.add(item);
    } else {
      final idx = nextItems.indexWhere((i) => i.id == item.id);
      if (idx >= 0) {
        nextItems[idx] = item;
      } else {
        nextItems.add(item);
      }
    }
    _snapshot = _snapshot.copyWith(items: nextItems, serverTimeUtc: nowUtc);
    _dirtyItemIds.add(item.id);
    notifyListeners();
    await _persistLocal();

    if (!hasServerAuth) return;
    final client = _apiClientFactory(_serverUrl, _apiToken);
    try {
      final saved = isNew ? await client.createItem(item) : await client.patchItem(item);
      final idx = _snapshot.items.indexWhere((i) => i.id == item.id);
      if (idx >= 0) {
        final synced = List<SuzuItem>.from(_snapshot.items)..[idx] = saved;
        _snapshot = _snapshot.copyWith(items: synced, serverTimeUtc: nowUtc);
      }
      _dirtyItemIds.remove(item.id);
      _syncState = SyncState.synced;
      _lastSyncedAtLocal = DateTime.now();
      notifyListeners();
      await _persistLocal();
    } on SuzuApiException catch (e) {
      _syncState = e.isUnauthorized ? SyncState.authError : SyncState.offline;
      notifyListeners();
    } catch (_) {
      _syncState = SyncState.offline;
      notifyListeners();
    } finally {
      client.close();
    }
  }

  Future<void> deleteItem(String id) async {
    final nextItems = _snapshot.items.where((i) => i.id != id).toList();
    _snapshot = _snapshot.copyWith(items: nextItems, serverTimeUtc: nowUtc);
    _dirtyItemIds.remove(id);
    notifyListeners();
    await _persistLocal();

    if (!hasServerAuth) return;
    final client = _apiClientFactory(_serverUrl, _apiToken);
    try {
      await client.deleteItem(id);
      _syncState = SyncState.synced;
      notifyListeners();
    } on SuzuApiException catch (e) {
      _syncState = e.isUnauthorized ? SyncState.authError : SyncState.offline;
      notifyListeners();
    } catch (_) {
      _syncState = SyncState.offline;
      notifyListeners();
    } finally {
      client.close();
    }
  }

  Future<void> addGame(Game game) async {
    final exists = _snapshot.games.any((g) => g.id == game.id);
    if (exists) {
      _selectedGameId = game.id;
      notifyListeners();
      return;
    }
    final nextGames = List<Game>.from(_snapshot.games)..add(game);
    _snapshot = _snapshot.copyWith(games: nextGames, serverTimeUtc: nowUtc);
    _selectedGameId = game.id;
    notifyListeners();
    await _persistLocal();

    if (!hasServerAuth) return;
    final client = _apiClientFactory(_serverUrl, _apiToken);
    try {
      await client.createGame(game);
      _syncState = SyncState.synced;
      notifyListeners();
    } on SuzuApiException catch (e) {
      _syncState = e.isUnauthorized ? SyncState.authError : SyncState.offline;
      notifyListeners();
    } catch (_) {
      _syncState = SyncState.offline;
      notifyListeners();
    } finally {
      client.close();
    }
  }

  Future<SuzuSnapshot> _pullOrFlushDirty(SuzuApiClient client) async {
    if (_dirtyItemIds.isNotEmpty) {
      final dirtyItems = _snapshot.items
          .where((i) => _dirtyItemIds.contains(i.id))
          .toList(growable: false);
      if (dirtyItems.isNotEmpty) {
        final syncedIds = dirtyItems.map((i) => i.id).toSet();
        final fetched = await client.pushPartialImport(
          games: _snapshot.games,
          items: dirtyItems,
        );
        _dirtyItemIds.removeAll(syncedIds);
        return _mergePreservingDirty(fetched);
      }
      _dirtyItemIds.clear();
    }
    final fetched = await client.fetchBootstrap();
    return _mergePreservingDirty(fetched);
  }

  Future<void> refreshFromServer() async {
    if (!hasServerAuth) {
      _syncState = SyncState.localPreview;
      notifyListeners();
      return;
    }
    _syncState = SyncState.syncing;
    notifyListeners();
    final client = _apiClientFactory(_serverUrl, _apiToken);
    try {
      _snapshot = await _pullOrFlushDirty(client);
      _syncState = SyncState.synced;
      _lastSyncedAtLocal = DateTime.now();
      notifyListeners();
      await _persistLocal();
    } on SuzuApiException catch (e) {
      _syncState = e.isUnauthorized ? SyncState.authError : SyncState.offline;
      notifyListeners();
    } catch (_) {
      _syncState = SyncState.offline;
      notifyListeners();
    } finally {
      client.close();
    }
  }

  Future<String> testAndPullFromServer({
    required String serverUrl,
    required String apiToken,
  }) async {
    _serverUrl = SuzuApiClient.normalizeBaseUrl(serverUrl);
    _apiToken = apiToken.trim();
    if (_apiToken.isEmpty) {
      _syncState = SyncState.localPreview;
      notifyListeners();
      await _persistLocal();
      return 'Saved settings (Local Preview mode — token is empty).';
    }

    _syncState = SyncState.syncing;
    notifyListeners();
    final client = _apiClientFactory(_serverUrl, _apiToken);
    try {
      await client.checkHealth();
      _snapshot = await _pullOrFlushDirty(client);
      _syncState = SyncState.synced;
      _lastSyncedAtLocal = DateTime.now();
      notifyListeners();
      await _persistLocal();
      return 'Connected to server and synced ${_snapshot.items.length} items!';
    } on SuzuApiException catch (e) {
      _syncState = e.isUnauthorized ? SyncState.authError : SyncState.offline;
      notifyListeners();
      await _persistLocal();
      return e.isUnauthorized
          ? 'Server reachable, but SUZU_TOKEN was rejected (HTTP ${e.statusCode}).'
          : 'Server returned error: ${e.message}';
    } catch (e) {
      _syncState = SyncState.offline;
      notifyListeners();
      await _persistLocal();
      return 'Could not reach $_serverUrl ($e). Settings saved locally.';
    } finally {
      client.close();
    }
  }

  Future<String> pushLocalSnapshotToServer({
    required String serverUrl,
    required String apiToken,
  }) async {
    _serverUrl = SuzuApiClient.normalizeBaseUrl(serverUrl);
    _apiToken = apiToken.trim();
    if (!hasServerAuth) {
      return 'Enter both Server URL and SUZU_TOKEN before pushing.';
    }
    _syncState = SyncState.syncing;
    notifyListeners();
    final client = _apiClientFactory(_serverUrl, _apiToken);
    try {
      final merged = await client.pushSnapshot(_snapshot);
      _dirtyItemIds.clear();
      _snapshot = merged;
      _syncState = SyncState.synced;
      _lastSyncedAtLocal = DateTime.now();
      notifyListeners();
      await _persistLocal();
      return 'Pushed local tasks to server (${merged.items.length} items now synced).';
    } on SuzuApiException catch (e) {
      _syncState = e.isUnauthorized ? SyncState.authError : SyncState.offline;
      notifyListeners();
      return 'Push failed (HTTP ${e.statusCode}): ${e.message}';
    } catch (e) {
      _syncState = SyncState.offline;
      notifyListeners();
      return 'Push failed: $e';
    } finally {
      client.close();
    }
  }

  Future<void> forceRefreshWidget() => _storage.refreshWidget();
}
