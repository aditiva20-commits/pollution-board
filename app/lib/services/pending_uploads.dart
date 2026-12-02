import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../api.dart';
import 'evidence.dart';

/// Evidence files and final steps (seal / reprint completion) that must reach the server.
/// Stored on disk so nothing is lost if the network drops or the app is closed.
class PendingUploads extends ChangeNotifier {
  PendingUploads._();
  static final PendingUploads I = PendingUploads._();

  List<Json> items = [];
  List<Json> finals = [];
  bool busy = false;

  int get count => items.length + finals.length;
  bool hasFor(String subId) => items.any((e) => e['subId'] == subId) || finals.any((e) => e['subId'] == subId);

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

  Future<void> _save() async {
    final f = await _file();
    await f.writeAsString(jsonEncode({'items': items, 'finals': finals}), flush: true);
    notifyListeners();
  }

  Future<void> addFile(Json item) async {
    items.add(item);
    await _save();
  }

  /// type: 'seal' (body = {checklist, videoGps}) or 'reprint' (reprintId)
  Future<void> addFinal(Json fin) async {
    finals.removeWhere((f) => f['subId'] == fin['subId'] && f['type'] == fin['type']);
    finals.add(fin);
    await _save();
  }

  /// Uploads everything for one sample, then performs its final step. Returns the updated sample, if any.
  Future<Json?> flushSub(String subId) async {
    Json? result;
    for (final it in items.where((e) => e['subId'] == subId).toList()) {
      try {
        await Api.I.upload(
          subId: subId,
          kind: it['kind'] as String,
          path: it['path'] as String,
          sha256: it['sha256'] as String,
          mime: it['mime'] as String,
          capturedAt: DateTime.tryParse(it['capturedAt'] as String? ?? ''),
          durationMs: (it['durationMs'] as num?)?.toInt(),
          reprintId: it['reprintId'] as String?,
          meta: it['meta'] == null ? null : Json.from(it['meta'] as Map),
        );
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
      if (fin['type'] == 'seal') {
        result = Json.from(await Api.I.post('/subs/$subId/seal', fin['body']) as Map);
      } else {
        result = Json.from(await Api.I.post('/reprints/${fin['reprintId']}/complete') as Map);
      }
      finals.remove(fin);
      await _save();
    }
    return result;
  }

  Future<String?> flushAll() async {
    if (busy) return null;
    busy = true;
    notifyListeners();
    String? error;
    try {
      final subs = {...items.map((e) => e['subId'] as String), ...finals.map((e) => e['subId'] as String)};
      for (final s in subs) {
        try {
          await flushSub(s);
        } catch (e) {
          error = e.toString();
        }
      }
    } finally {
      busy = false;
      notifyListeners();
    }
    return error;
  }
}
