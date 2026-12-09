import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../api.dart';
import '../demo.dart';
import 'evidence.dart';

/// Evidence files and final steps (seal / reprint completion / lab receipt) that must reach the server.
/// Saved on disk, so nothing is lost if the network drops or the app is closed. While the app is open,
/// everything waiting is retried automatically every 30 seconds; large videos resume where they stopped.
class PendingUploads extends ChangeNotifier {
  PendingUploads._();
  static final PendingUploads I = PendingUploads._();

  List<Json> items = [];
  List<Json> finals = [];
  bool busy = false;
  String? lastError;
  // progress of the file being sent now
  String? currentName;
  int sent = 0, total = 0;
  Timer? _timer;

  int get count => items.length + finals.length;
  bool hasFor(String subId) => items.any((e) => e['subId'] == subId) || finals.any((e) => e['subId'] == subId);
  double? get progress => total > 0 ? sent / total : null;

  Future<File> _file() async => File('${(await Evidence.dir()).path}/pending.json');

  Future<void> load() async {
    try {
      final f = await _file();
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map;
        items = (j['items'] as List).map((e) => Json.from(e as Map)).toList();
        finals = (j['finals'] as List).map((e) => Json.from(e as Map)).toList();
      }
    } catch (_) {}
    notifyListeners();
  }

  /// Background sync while the app is open (signed in).
  void startAutoSync() {
    if (Demo.on) return;
    _timer ??= Timer.periodic(const Duration(seconds: 30), (_) {
      if (count > 0 && !busy && Api.I.token != null) flushAll();
    });
  }

  void stopAutoSync() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _save() async {
    final f = await _file();
    await f.writeAsString(jsonEncode({'items': items, 'finals': finals}), flush: true);
    notifyListeners();
  }

  Future<void> addFile(Json item) async {
    items.add(item);
    await _save();
  }

  /// type: 'seal' (body = {checklist, videoGps}), 'reprint' (reprintId) or 'receipt' (code, body = {condition, remark})
  Future<void> addFinal(Json fin) async {
    finals.removeWhere((f) => f['subId'] == fin['subId'] && f['type'] == fin['type']);
    finals.add(fin);
    await _save();
  }

  Future<void> _sendOne(Json it) async {
    final subId = it['subId'] as String;
    final kind = it['kind'] as String;
    final path = it['path'] as String;
    final meta = it['meta'] == null ? null : Json.from(it['meta'] as Map);
    final capturedAt = DateTime.tryParse(it['capturedAt'] as String? ?? '');
    currentName = kind == 'photo' ? 'Photo' : kind == 'lab_video' ? 'Lab video' : 'Video';
    sent = 0;
    total = await File(path).length();
    notifyListeners();
    if (kind == 'photo' && total < 4 * 1024 * 1024) {
      await Api.I.upload(
          subId: subId, kind: kind, path: path, sha256: it['sha256'] as String, mime: it['mime'] as String,
          capturedAt: capturedAt, durationMs: (it['durationMs'] as num?)?.toInt(), reprintId: it['reprintId'] as String?, meta: meta);
    } else {
      await Api.I.uploadResumable(
        subId: subId, kind: kind, path: path, sha256: it['sha256'] as String, mime: it['mime'] as String,
        capturedAt: capturedAt, durationMs: (it['durationMs'] as num?)?.toInt(), reprintId: it['reprintId'] as String?, meta: meta,
        onProgress: (s, t) {
          sent = s;
          total = t;
          notifyListeners();
        },
      );
    }
  }

  /// Uploads everything for one sample, then performs its final step. Returns the updated sample, if any.
  Future<Json?> flushSub(String subId) async {
    Json? result;
    try {
      for (final it in items.where((e) => e['subId'] == subId).toList()) {
        try {
          await _sendOne(it);
        } on ApiException catch (e) {
          if (e.isNetwork || e.status >= 500) rethrow;
          if (e.code != 'bad_state') rethrow; // keep file; needs attention
        }
        items.remove(it);
        await _save();
        try {
          await File(it['path'] as String).delete();
        } catch (_) {}
      }
      for (final fin in finals.where((e) => e['subId'] == subId).toList()) {
        switch (fin['type']) {
          case 'seal':
            result = Json.from(await Api.I.post('/subs/$subId/seal', fin['body']) as Map);
          case 'reprint':
            result = Json.from(await Api.I.post('/reprints/${fin['reprintId']}/complete') as Map);
          case 'receipt':
            result = Json.from(await Api.I.post('/samples/${Uri.encodeComponent(fin['code'] as String)}/receipt', fin['body']) as Map);
        }
        finals.remove(fin);
        await _save();
      }
    } finally {
      currentName = null;
      sent = total = 0;
      notifyListeners();
    }
    return result;
  }

  Future<String?> flushAll() async {
    if (busy) return null;
    busy = true;
    lastError = null;
    notifyListeners();
    try {
      final subs = {...items.map((e) => e['subId'] as String), ...finals.map((e) => e['subId'] as String)};
      for (final s in subs) {
        try {
          await flushSub(s);
        } catch (e) {
          lastError = e.toString();
        }
      }
    } finally {
      busy = false;
      notifyListeners();
    }
    return lastError;
  }
}
