import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:qr/qr.dart';

class RenderedLabel {
  final ui.Image landscape; // as read by people: wide label
  final ui.Image printable; // rotated 90° so the barcode runs along the paper
  final Uint8List png;
  RenderedLabel(this.landscape, this.printable, this.png);
}

/// Draws the tamper-evident label from the data the server returned for this print.
class LabelRenderer {
  /// [paperDots] = printable width of the thermal head (384 for 58 mm, 576 for 80 mm).
  static Future<RenderedLabel> render(Map<String, dynamic> label, {int paperDots = 384}) async {
    final h = paperDots.toDouble();
    // 100 mm long label on 58 mm paper: a protected QR on the left, details on the right
    final w = (h * 800 / 384).roundToDouble();
    final k = h / 384.0;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec, Rect.fromLTWH(0, 0, w, h));
    c.scale(k);
    final W = w / k;
    const H = 384.0;
    final black = Paint()..color = Colors.black;
    c.drawRect(const Rect.fromLTWH(0, 0, 10000, 10000), Paint()..color = Colors.white);
    c.drawRect(Rect.fromLTWH(2, 2, W - 4, H - 4), Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4);

    void text(String s, double x, double y, double size, {bool bold = false, Color color = Colors.black, double? maxW, TextAlign align = TextAlign.left}) {
      final tp = TextPainter(
        text: TextSpan(text: s, style: TextStyle(color: color, fontSize: size, fontWeight: bold ? FontWeight.w800 : FontWeight.w400, fontFamily: 'Roboto')),
        textDirection: TextDirection.ltr,
        textAlign: align,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: maxW ?? (W - x - 12));
      final dx = align == TextAlign.center ? x - tp.width / 2 : x;
      tp.paint(c, Offset(dx, y));
    }

    final copy = label['copy'] as String;
    final code = label['sampleCode'] as String;
    final reprint = (label['reprintNo'] as num?)?.toInt() ?? 0;
    text('POLLUTION BOARD · SAMPLE SEAL', 18, 14, 25, bold: true, maxW: W - 120);
    text(label['instruction'] as String? ?? '', 18, 48, 18, maxW: W - 120);
    c.drawRect(Rect.fromLTWH(W - 88, 10, 78, 78), black);
    text(copy, W - 49, 14, 60, bold: true, color: Colors.white, maxW: 78, align: TextAlign.center);

    // Protected QR: carries only an encrypted token ("UPPCB1:…") that the Pollution Board app
    // can open; a normal camera / QR app shows meaningless text. Drawn in whole printer dots.
    final payload = (label['qr'] as String?) ?? code;
    final qr = QrImage(QrCode.fromData(data: payload, errorCorrectLevel: QrErrorCorrectLevel.M));
    final n = qr.moduleCount;
    final avail = (H - 100 - 14) * k; // below the header, in dots
    final m = math.max(3, (avail / (n + 4)).floor()); // 2-module quiet zone each side
    c.save();
    c.scale(1 / k);
    final qx = (16 * k).roundToDouble() + 2 * m, qy = (98 * k).roundToDouble() + 2 * m;
    for (var r = 0; r < n; r++) {
      for (var col = 0; col < n; col++) {
        if (qr.isDark(r, col)) c.drawRect(Rect.fromLTWH(qx + col * m, qy + r * m, m.toDouble(), m.toDouble()), black);
      }
    }
    c.restore();
    final tx = 16 + (n + 4) * m / k + 12;
    final tw = W - tx - 14;
    text('Sample code', tx, 104, 16, color: const Color(0xFF555555), maxW: tw);
    text(code, tx, 124, 32, bold: true, maxW: tw);
    text('${label['testName']}', tx, 176, 20, bold: true, maxW: tw);
    text('${label['place']}', tx, 204, 18, maxW: tw);
    final at = DateTime.tryParse(label['printedAt'] as String? ?? '')?.toLocal();
    text(at != null ? _stamp(at) : '', tx, 232, 18, maxW: tw);
    text('${label['officer']}', tx, 258, 18, maxW: tw);
    text('Scan only with the Pollution Board app', tx, 352, 14, color: const Color(0xFF555555), maxW: tw);
    if (reprint > 0) {
      c.drawRect(Rect.fromLTWH(tx, 284, math.min(232, tw), 60), black);
      text('REPRINT #$reprint', tx + 10, 288, 22, bold: true, color: Colors.white, maxW: math.min(220, tw - 10));
      text('Approved: ${label['approvedBy'] ?? ''}', tx + 10, 318, 15, color: Colors.white, maxW: math.min(220, tw - 10));
    }

    final land = await rec.endRecording().toImage(w.toInt(), h.toInt());
    final rec2 = ui.PictureRecorder();
    final c2 = Canvas(rec2);
    c2.translate(h, 0);
    c2.rotate(math.pi / 2);
    c2.drawImage(land, Offset.zero, Paint());
    final rot = await rec2.endRecording().toImage(h.toInt(), w.toInt());
    final png = await land.toByteData(format: ui.ImageByteFormat.png);
    return RenderedLabel(land, rot, png!.buffer.asUint8List());
  }

  static String _stamp(DateTime d) {
    String t(int n) => n.toString().padLeft(2, '0');
    return '${t(d.day)}/${t(d.month)}/${d.year} ${t(d.hour)}:${t(d.minute)}';
  }

  /// ESC/POS raster commands (GS v 0) in bands, for portable Bluetooth thermal printers.
  static Future<Uint8List> escPos(ui.Image img) async {
    final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final w = img.width, h = img.height;
    final bw = (w + 7) ~/ 8;
    final out = BytesBuilder();
    out.add([0x1B, 0x40]); // init
    const band = 128;
    for (var y0 = 0; y0 < h; y0 += band) {
      final rows = math.min(band, h - y0);
      out.add([0x1D, 0x76, 0x30, 0x00, bw & 0xFF, bw >> 8, rows & 0xFF, rows >> 8]);
      final buf = Uint8List(bw * rows);
      for (var y = 0; y < rows; y++) {
        for (var x = 0; x < w; x++) {
          final i = ((y0 + y) * w + x) * 4;
          final lum = data.getUint8(i) * 0.3 + data.getUint8(i + 1) * 0.59 + data.getUint8(i + 2) * 0.11;
          if (lum < 128 && data.getUint8(i + 3) > 128) buf[y * bw + (x >> 3)] |= 0x80 >> (x & 7);
        }
      }
      out.add(buf);
    }
    out.add([0x0A, 0x0A, 0x0A, 0x0A]);
    return out.toBytes();
  }
}
