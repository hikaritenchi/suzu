import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/suzu_models.dart';

class SuzuApiException implements Exception {
  const SuzuApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  bool get isUnauthorized => statusCode == 401 || statusCode == 403;

  @override
  String toString() => 'SuzuApiException($statusCode): $message';
}

class SuzuApiClient {
  SuzuApiClient({
    required String baseUrl,
    required String apiToken,
    http.Client? httpClient,
  })  : baseUrl = normalizeBaseUrl(baseUrl),
        apiToken = apiToken.trim(),
        _http = httpClient ?? http.Client();

  final String baseUrl;
  final String apiToken;
  final http.Client _http;

  static const Duration _timeout = Duration(seconds: 10);

  static String normalizeBaseUrl(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  Map<String, String> _headers({bool includeAuth = true}) {
    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json',
    };
    if (includeAuth && apiToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $apiToken';
      headers['X-Suzu-Token'] = apiToken;
    }
    return headers;
  }

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Future<Map<String, dynamic>> checkHealth() async {
    final response = await _http
        .get(_uri('/api/health'), headers: _headers(includeAuth: false))
        .timeout(_timeout);
    return _decodeJson(response);
  }

  Future<SuzuSnapshot> fetchBootstrap() async {
    final response =
        await _http.get(_uri('/api/bootstrap'), headers: _headers()).timeout(_timeout);
    return SuzuSnapshot.fromJson(_decodeJson(response));
  }

  Future<SuzuItem> performItemAction(String id, String action) async {
    final response = await _http
        .post(
          _uri('/api/items/${Uri.encodeComponent(id)}/action'),
          headers: _headers(),
          body: jsonEncode({'action': action}),
        )
        .timeout(_timeout);
    final data = _decodeJson(response);
    return SuzuItem.fromJson(data['item'] as Map<String, dynamic>);
  }

  Future<SuzuItem> createItem(SuzuItem item) async {
    final response = await _http
        .post(
          _uri('/api/items'),
          headers: _headers(),
          body: jsonEncode(item.toJson()),
        )
        .timeout(_timeout);
    final data = _decodeJson(response);
    return SuzuItem.fromJson(data['item'] as Map<String, dynamic>);
  }

  Future<SuzuItem> patchItem(SuzuItem item) async {
    final response = await _http
        .patch(
          _uri('/api/items/${Uri.encodeComponent(item.id)}'),
          headers: _headers(),
          body: jsonEncode(item.toJson()),
        )
        .timeout(_timeout);
    final data = _decodeJson(response);
    return SuzuItem.fromJson(data['item'] as Map<String, dynamic>);
  }

  Future<void> deleteItem(String id) async {
    final response = await _http
        .delete(_uri('/api/items/${Uri.encodeComponent(id)}'), headers: _headers())
        .timeout(_timeout);
    _decodeJson(response);
  }

  Future<Game> createGame(Game game) async {
    final response = await _http
        .post(
          _uri('/api/games'),
          headers: _headers(),
          body: jsonEncode(game.toJson()),
        )
        .timeout(_timeout);
    final data = _decodeJson(response);
    return Game.fromJson(data['game'] as Map<String, dynamic>);
  }

  Future<SuzuSnapshot> pushPartialImport({
    List<Game> games = const [],
    List<ResetRule> resetRules = const [],
    List<SuzuItem> items = const [],
  }) async {
    final response = await _http
        .post(
          _uri('/api/import'),
          headers: _headers(),
          body: jsonEncode({
            'games': games.map((g) => g.toJson()).toList(),
            'resetRules': resetRules.map((r) => r.toJson()).toList(),
            'items': items.map((i) => i.toJson()).toList(),
          }),
        )
        .timeout(_timeout);
    return SuzuSnapshot.fromJson(_decodeJson(response));
  }

  Future<SuzuSnapshot> pushSnapshot(SuzuSnapshot snapshot) => pushPartialImport(
        games: snapshot.games,
        resetRules: snapshot.resetRules,
        items: snapshot.items,
      );

  Map<String, dynamic> _decodeJson(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String msg = 'HTTP ${response.statusCode}';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic> && decoded['error'] != null) {
          msg = decoded['error'].toString();
        }
      } catch (_) {}
      throw SuzuApiException(response.statusCode, msg);
    }
    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic>) return decoded;
    throw SuzuApiException(response.statusCode, 'Unexpected JSON payload');
  }

  void close() => _http.close();
}
