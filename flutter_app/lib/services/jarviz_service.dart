import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../jarviz/commands.dart';

class JarvizException implements Exception {
  JarvizException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
}

class JarvizResult<T> {
  const JarvizResult.success(this.data) : error = null, success = true;
  const JarvizResult.failure(this.error) : data = null, success = false;
  final T? data;
  final String? error;
  final bool success;
}

class JarvizReply {
  const JarvizReply(this.text, {this.route, this.usedModel = false});
  final String text;
  final String? route;
  final bool usedModel;

  factory JarvizReply.read(Map<String, dynamic> body) {
    final data = body['data'];
    final nested = data is Map ? data : const {};
    final answer = nested['response'] ?? body['response'];
    if (body['ok'] == false || answer is! String || answer.trim().isEmpty) {
      throw JarvizException('Keine verwertbare Antwort erhalten.');
    }
    final actions = nested['actions'];
    String? route;
    if (actions is List && actions.isNotEmpty) {
      if (actions.length != 1) throw JarvizException('Unklare Aktion verworfen.');
      final action = actions.first;
      final payload = action is Map && action['type'] == 'open_route'
          ? action['payload'] : null;
      final candidate = payload is Map ? payload['route'] : null;
      if (candidate is! String || !destinations.containsKey(candidate)) {
        throw JarvizException('Unbekannte Aktion verworfen.');
      }
      route = candidate;
    }
    return JarvizReply(answer.trim(), route: route, usedModel: nested['mode'] == 'model');
  }
}

/// One transport shared by the app. No UID, key, persistent memory or role is
/// needed by the local development server. Pair tokens never enter chat.
class JarvizService {
  JarvizService({http.Client? client, String? baseUrl})
      : _client = client ?? http.Client(), _override = baseUrl;

  final String? _override;
  final http.Client _client;
  WebSocketChannel? _channel;

  Uri _endpoint(String path) {
    final value = _override ?? dotenv.maybeGet('JARVIZ_BASE_URL')?.trim() ?? '';
    final base = Uri.parse(value.isEmpty ? 'http://127.0.0.1:5000' : value);
    final local = const ['127.0.0.1', 'localhost', '::1'].contains(base.host);
    if (!local || base.scheme != 'http' || base.port != 5000 ||
        base.userInfo.isNotEmpty || base.hasQuery || base.hasFragment) {
      throw JarvizException('Für diesen Test ist der lokale Server auf Port 5000 nötig.');
    }
    return base.replace(path: path);
  }

  Future<Map<String, dynamic>> _call(String path, {
    Map<String, Object?>? body, String? token, int timeout = 4,
  }) async {
    final request = http.Request(body == null ? 'GET' : 'POST', _endpoint(path))
      ..followRedirects = false;
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    final response = await _client.send(request).then(http.Response.fromStream)
        .timeout(Duration(seconds: timeout));
    if (response.statusCode != 200) {
      throw JarvizException('Anfrage fehlgeschlagen.', statusCode: response.statusCode);
    }
    final content = jsonDecode(utf8.decode(response.bodyBytes));
    if (content is! Map<String, dynamic> || content['ok'] == false) {
      throw JarvizException('Unvollständige Antwort.');
    }
    return content;
  }

  /// null = no compatible server, false = local server without a model key.
  Future<bool?> modelAvailable() async {
    try {
      final status = await _call('/api/status', timeout: 2);
      final caps = status['data']?['capabilities'];
      if (status['api_version'] != 'v1' || caps is! Map || caps['chat'] != true) return null;
      return caps['model'] == true;
    } catch (_) {
      return null;
    }
  }

  Future<JarvizResult<bool>> testConnection() async =>
      JarvizResult.success(await modelAvailable() != null);

  Future<JarvizReply> ask(String message, {
    required String persona, required String language,
    required List<Map<String, String>> history, required bool allowModel,
  }) async {
    final result = await _call('/api/chat', timeout: 21, body: {
      'message': message, 'lang': language,
      'context': {
        'persona': persona, 'allow_model': allowModel,
        if (allowModel) 'history': history,
      },
    });
    return JarvizReply.read(result);
  }

  Future<String> analyzeOutfit(Uint8List jpeg) async {
    if (jpeg.length > 4 * 1024 * 1024) throw JarvizException('Bild zu groß.');
    final body = await _call('/api/style', timeout: 22, body: {
      'allow_model': true, 'jpeg': base64Encode(jpeg),
    });
    return JarvizReply.read(body).text;
  }

  Future<String> pair(String code) async {
    final result = await _call('/api/companion/pair', body: {'code': code});
    final token = result['token'];
    if (token is! String || token.isEmpty) throw JarvizException('Kein Verbindungscode.');
    return token;
  }

  Future<void> laptop(String token, String action, String persona) async {
    final result = await _call('/api/companion/command', token: token,
        body: {'command': action, 'persona': persona});
    if (result['ok'] != true) throw JarvizException('Befehl nicht bestätigt.');
  }

  // Compatibility with older callers. These never opt into sending data to a model.
  Future<JarvizResult<String>> sendCommand(String command,
      {String? userId, String? projectId}) async {
    try {
      final reply = await ask(command, persona: 'Jarviz', language: 'de',
          history: const [], allowModel: false);
      return JarvizResult.success(reply.text);
    } catch (_) {
      return const JarvizResult.failure('Server nicht erreichbar.');
    }
  }

  Future<JarvizResult<Map<String, dynamic>>> getModules() async {
    try {
      return JarvizResult.success(await _call('/api/modules'));
    } catch (_) {
      return const JarvizResult.failure('Modulliste nicht verfügbar.');
    }
  }

  Future<void> connectWebSocket() async {
    if (_channel != null) return;
    final channel = WebSocketChannel.connect(_endpoint('/ws').replace(scheme: 'ws'));
    _channel = channel;
    channel.stream.listen((event) {
      if (event is! String) return;
      try {
        final data = jsonDecode(event);
        if (data is Map && data['type'] == 'ping') {
          channel.sink.add('{"type":"pong"}');
        }
      } on FormatException {
        return;
      }
    }, onError: (Object _) {
      if (_channel == channel) _channel = null;
    }, onDone: () {
      if (_channel == channel) _channel = null;
    });
    try {
      await channel.ready;
      if (_channel == channel) channel.sink.add('{"type":"hello","api_version":"v1"}');
    } catch (_) {
      if (_channel == channel) _channel = null;
    }
  }

  void dispose() {
    _channel?.sink.close();
    _channel = null;
    _client.close();
  }
}
