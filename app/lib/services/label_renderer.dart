import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'code128.dart';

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
    // 100 mm long label on 58 mm paper: room for a barcode with 3-dot (0.375 mm) bars that phones read easily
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

    // Barcode drawn in real printer dots (no scaling): every module is a whole number of dots (min 3),
    // and each bar is 1 dot narrower to cancel thermal ink spread. 10-module quiet zone on each side.
    final widths = Code128.widths(code);
    final mods = widths.fold<int>(0, (a, b) => a + b);
    final m = math.max(3, ((w - 40 * k) / (mods + 20)).floor());
    final shave = m >= 3 ? 1 : 0;
    c.save();
    c.scale(1 / k);
    var x = ((w - mods * m) / 2).floorToDouble();
    final top = (96 * k).roundToDouble(), barH = (146 * k).roundToDouble();
    for (var i = 0; i < widths.length; i++) {
      final bw = (widths[i] * m).toDouble();
      if (i.isEven) c.drawRect(Rect.fromLTWH(x, top, bw - shave, barH), black);
      x += bw;
    }
    c.restore();
    text(code, W / 2, 248, 30, bold: true, maxW: W - 20, align: TextAlign.center);
    text('${label['testName']} · ${label['place']}', 18, 292, 19, maxW: reprint > 0 ? W - 270 : W - 30);
    final at = DateTime.tryParse(label['printedAt'] as String? ?? '')?.toLocal();
    text('${at != null ? _stamp(at) : ''} · ${label['officer']}', 18, 322, 18, maxW: reprint > 0 ? W - 270 : W - 30);
    if (reprint > 0) {
      c.drawRect(Rect.fromLTWH(W - 244, 284, 232, 66), black);
      text('REPRINT #$reprint', W - 232, 290, 23, bold: true, color: Colors.white, maxW: 220);
      text('Approved: ${label['approvedBy'] ?? ''}', W - 232, 322, 16, color: Colors.white, maxW: 220);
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
