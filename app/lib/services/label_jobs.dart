import 'dart:typed_data';

import '../api.dart';
import 'printer_service.dart';

/// Issues barcode labels on the server and prints them (photo process – no video running).
/// A label that does not come out of the printer is reported so it can be printed again without approval.
class LabelJobs {
  /// Returns the labels that printed. Throws with a readable message on the first failure.
  static Future<List<(String, Uint8List)>> printCopies(String subId, List<String> copies, {String? reprintId}) async {
    if (!PrinterService.I.ready) throw Exception('Select the label printer first');
    final out = <(String, Uint8List)>[];
    for (final copy in copies) {
      Json res;
      try {
        res = Json.from(await Api.I.post('/subs/$subId/prints', {
          'copy': copy,
          'printer': PrinterService.I.name,
          if (reprintId != null) 'reprintId': reprintId,
        }) as Map);
      } on ApiException catch (e) {
        if (e.code == 'already_printed') continue;
        rethrow;
      }
      try {
        out.add((copy, await PrinterService.I.printLabel(Json.from(res['label'] as Map))));
      } catch (e) {
        var reported = false;
        for (var i = 0; i < 3 && !reported; i++) {
          try {
            await Api.I.post('/subs/$subId/prints/${res['printId']}/failed', {'reason': e.toString().split('\n').first});
            reported = true;
          } catch (_) {
            await Future<void>.delayed(Duration(seconds: 1 + i * 2));
          }
        }
        throw Exception(reported
            ? 'Label $copy did not print ($e). Fix the printer and tap Print again – no approval needed.'
            : 'Label $copy did not print and the server could not be told (no network). Request a reprint if it cannot be printed again.');
      }
    }
    return out;
  }
}
