import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import 'config.dart';

class ApiException implements Exception {
  final int status;
  final String code;
  final String message;
  ApiException(this.status, this.code, this.message);
  bool get isNetwork => status == 0;
  @override
  String toString() => message;
}

typedef Json = Map<String, dynamic>;

/// Thin REST client for the Pollution Board API.
class Api {
  Api._();
  static final Api I = Api._();

  final _store = const FlutterSecureStorage();
  /// Replaceable for the automated screen catalogue (a fake server).
  http.Client _client = http.Client();
  set client(http.Client c) => _client = c;
  String baseUrl = AppConfig.defaultApiBase;
  String? token;
  void Function()? onUnauthorized;

  Future<void> load() async {
    try {
      baseUrl = (await _store.read(key: 'api_base')) ?? AppConfig.defaultApiBase;
      token = await _store.read(key: 'token');
    } catch (_) {
      token = null;
    }
  }

  Future<void> setBaseUrl(String url) async {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (!u.endsWith('/api')) u = '$u/api';
    baseUrl = u;
    await _store.write(key: 'api_base', value: u);
  }

  Future<void> setToken(String? t) async {
    token = t;
    if (t == null) {
      await _store.delete(key: 'token');
    } else {
      await _store.write(key: 'token', value: t);
    }
  }

  Map<String, String> get authHeader => {if (token != null) 'Authorization': 'Bearer $token'};
  String mediaUrl(String id) => '$baseUrl/media/$id/file';

  Future<dynamic> get(String path) => _send('GET', path);
  Future<dynamic> post(String path, [Object? body]) => _send('POST', path, body);
  Future<dynamic> put(String path, Object? body) => _send('PUT', path, body);
  Future<dynamic> delete(String path) => _send('DELETE', path);

  Future<Json> getMap(String path) async => Json.from(await get(path) as Map);
  Future<List<Json>> getList(String path) async =>
      (await get(path) as List).map((e) => Json.from(e as Map)).toList();

  Future<dynamic> _send(String method, String path, [Object? body]) async {
    final req = http.Request(method, Uri.parse('$baseUrl$path'));
    req.headers.addAll({'Content-Type': 'application/json', ...authHeader});
    if (body != null) req.body = jsonEncode(body);
    try {
      // 90 s: a free-plan server that was asleep takes up to a minute to wake up
      final streamed = await _client.send(req).timeout(const Duration(seconds: 90));
      return _decode(await http.Response.fromStream(streamed));
    } on TimeoutException {
      throw ApiException(0, 'timeout', 'The server did not respond. If it was asleep it may still be starting – try again in a minute.');
    } on SocketException {
      throw ApiException(0, 'offline', 'Cannot reach the server. Check your internet connection.');
    } on http.ClientException catch (e) {
      throw ApiException(0, 'offline', 'Connection problem: ${e.message}');
    } on HandshakeException {
      throw ApiException(0, 'tls', 'Secure connection to the server failed.');
    }
  }

  dynamic _decode(http.Response res) {
    dynamic data;
    try {
      data = res.body.isEmpty ? null : jsonDecode(res.body);
    } catch (_) {
      data = null;
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return data;
    final msg = data is Map && data['error'] != null ? data['error'].toString() : 'Server error (${res.statusCode})';
    final code = data is Map && data['code'] != null ? data['code'].toString() : 'http_${res.statusCode}';
    if (res.statusCode == 401 && token != null) onUnauthorized?.call();
    throw ApiException(res.statusCode, code, msg);
  }

  /// Upload a photo or video. The server re-hashes and rejects the file if the hash differs.
  Future<Json> upload({
    required String subId,
    required String kind,
    required String path,
    required String sha256,
    required String mime,
    DateTime? capturedAt,
    int? durationMs,
    String source = 'in_app_camera',
    String? reprintId,
    Map<String, dynamic>? meta,
  }) async {
    final req = http.MultipartRequest('POST', Uri.parse('$baseUrl/subs/$subId/media'));
    req.headers.addAll(authHeader);
    req.fields['kind'] = kind;
    req.fields['sha256'] = sha256;
    req.fields['source'] = source;
    if (capturedAt != null) req.fields['capturedAt'] = capturedAt.toUtc().toIso8601String();
    if (durationMs != null) req.fields['durationMs'] = '$durationMs';
    if (reprintId != null) req.fields['reprintId'] = reprintId;
    if (meta != null) req.fields['meta'] = jsonEncode(meta);
    final parts = mime.split('/');
    final ext = path.contains('.') ? path.substring(path.lastIndexOf('.')) : '';
    req.files.add(await http.MultipartFile.fromPath('file', path,
        filename: '$kind$ext', contentType: MediaType(parts.first, parts.length > 1 ? parts[1] : 'octet-stream')));
    try {
      final streamed = await _client.send(req).timeout(const Duration(minutes: 30));
      return Json.from(_decode(await http.Response.fromStream(streamed)) as Map);
    } on TimeoutException {
      throw ApiException(0, 'timeout', 'Upload timed out. It will be retried.');
    } on SocketException {
      throw ApiException(0, 'offline', 'No connection. The file is saved on this device and will be retried.');
    } on http.ClientException catch (e) {
      throw ApiException(0, 'offline', 'Upload interrupted: ${e.message}');
    }
  }

  /// Large files: resumable upload in 4 MB chunks. If the connection drops, calling this again with the same
  /// file continues where it stopped (the server recognises the file by its SHA-256). Returns the stored media.
  Future<Json> uploadResumable({
    required String subId,
    required String kind,
    required String path,
    required String sha256,
    required String mime,
    DateTime? capturedAt,
    int? durationMs,
    String source = 'in_app_camera',
    String? reprintId,
    Map<String, dynamic>? meta,
    void Function(int sent, int total)? onProgress,
  }) async {
    final file = File(path);
    final size = await file.length();
    final init = Json.from(await post('/subs/$subId/uploads', {
      'kind': kind,
      'sizeBytes': size,
      'sha256': sha256,
      'mime': mime,
      'fileName': path.split(Platform.pathSeparator).last,
      if (capturedAt != null) 'capturedAt': capturedAt.toUtc().toIso8601String(),
      if (durationMs != null) 'durationMs': durationMs,
      'source': source,
      if (reprintId != null) 'reprintId': reprintId,
      if (meta != null) 'meta': meta,
    }) as Map);
    if (init['completed'] == true) return {'id': init['mediaId'], 'sha256': sha256};
    final id = init['uploadId'] as String;
    final chunk = (init['chunkBytes'] as num).toInt();
    final total = (init['totalChunks'] as num).toInt();
    final have = (init['received'] as List).map((e) => (e as num).toInt()).toSet();
    var sent = have.length * chunk;
    onProgress?.call(math.min(sent, size), size);
    final raf = await file.open();
    try {
      for (var i = 0; i < total; i++) {
        if (have.contains(i)) continue;
        await raf.setPosition(i * chunk);
        final Uint8List bytes = await raf.read(math.min(chunk, size - i * chunk));
        for (var attempt = 0;; attempt++) {
          try {
            final res = await _client
                .put(Uri.parse('$baseUrl/uploads/$id/chunks/$i'), headers: {...authHeader, 'Content-Type': 'application/octet-stream'}, body: bytes)
                .timeout(const Duration(minutes: 3));
            _decode(res);
            break;
          } on ApiException {
            rethrow;
          } catch (e) {
            if (attempt >= 3) throw ApiException(0, 'offline', 'Upload paused – no connection. It will continue automatically.');
            await Future<void>.delayed(Duration(seconds: 2 << attempt));
          }
        }
        sent += bytes.length;
        onProgress?.call(math.min(sent, size), size);
      }
    } finally {
      await raf.close();
    }
    return Json.from(await post('/uploads/$id/complete') as Map);
  }

  /// Ends a session on the server. Never triggers onUnauthorized (used while signing out).
  Future<void> revoke(String token) async {
    try {
      await _client.post(Uri.parse('$baseUrl/auth/logout'), headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// Raw bytes of an authenticated GET (e.g. the proforma PDF).
  Future<Uint8List> getBytes(String path) async {
    final res = await _client.get(Uri.parse('$baseUrl$path'), headers: authHeader).timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) throw ApiException(res.statusCode, 'download', 'Download failed (${res.statusCode})');
    return res.bodyBytes;
  }

  /// Download a media file to a local path (used on Windows to open videos externally).
  Future<void> download(String mediaId, File target) async {
    final res = await _client.get(Uri.parse(mediaUrl(mediaId)), headers: authHeader);
    if (res.statusCode != 200) throw ApiException(res.statusCode, 'download', 'Download failed (${res.statusCode})');
    await target.writeAsBytes(res.bodyBytes, flush: true);
  }
}
