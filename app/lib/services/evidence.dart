import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

/// SHA-256 helpers and the photo stamp (sample code, GPS, time burned into the image).
class Evidence {
  static Future<String> sha256OfFile(String path) async => (await sha256.bind(File(path).openRead()).first).toString();

  static Future<Directory> dir() async {
    final d = Directory('${(await getApplicationSupportDirectory()).path}/evidence');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// Copies a camera file into the app's private evidence folder so it survives until uploaded.
  static Future<String> keep(String source, String name) async {
    final target = '${(await dir()).path}/$name';
    await File(source).copy(target);
    try {
      await File(source).delete();
    } catch (_) {}
    return target;
  }

  /// Stamps a photo and saves it as JPEG. Returns the new file path.
  static Future<String> stampPhoto(Uint8List bytes, List<String> lines, String name, {int maxBytes = 3 * 1024 * 1024, int maxSide = 4032}) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final src = (await codec.getNextFrame()).image;
    // Camera resolution up to maxSide (4032 px ≈ 12 MP; guided photos use 2560 px ≈ 5 MP); the JPEG is then kept under the size limit.
    final double scale = (maxSide / (src.width > src.height ? src.width : src.height)).clamp(0.1, 1.0).toDouble();
    final w = (src.width * scale).round(), h = (src.height * scale).round();
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawImageRect(src, Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..filterQuality = FilterQuality.medium);
    final double fs = (h * 0.026).clamp(14.0, 40.0).toDouble();
    final bandH = fs * 1.45 * lines.length + fs * 0.8;
    c.drawRect(Rect.fromLTWH(0, h - bandH, w.toDouble(), bandH), Paint()..color = const Color(0xA6000000));
    for (var i = 0; i < lines.length; i++) {
      final tp = TextPainter(
        text: TextSpan(text: lines[i], style: TextStyle(color: Colors.white, fontSize: fs, fontWeight: i == 0 ? FontWeight.w700 : FontWeight.w400)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: w - fs);
      tp.paint(c, Offset(fs / 2, h - bandH + fs * 0.4 + i * fs * 1.45));
    }
    final out = await rec.endRecording().toImage(w, h);
    final raw = (await out.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final jpg = await compute(_encodeJpg, _Raw(w, h, raw.buffer.asUint8List(), maxBytes));
    final path = '${(await dir()).path}/$name';
    await File(path).writeAsBytes(jpg, flush: true);
    return path;
  }
}

class _Raw {
  final int w, h, maxBytes;
  final Uint8List rgba;
  _Raw(this.w, this.h, this.rgba, this.maxBytes);
}

/// Best quality that fits: lowers JPEG quality first, and only shrinks the image if quality 60 is still too big.
Uint8List _encodeJpg(_Raw r) {
  var im = img.Image.fromBytes(width: r.w, height: r.h, bytes: r.rgba.buffer, numChannels: 4, order: img.ChannelOrder.rgba);
  final limit = (r.maxBytes * 0.97).floor(); // margin under the server's limit
  // Each encode of a large photo takes seconds on a phone, so start with a quality that usually fits first time.
  final mp = r.w * r.h / 1e6;
  final steps = mp > 8 ? const [82, 70, 60] : const [88, 76, 64];
  while (true) {
    for (final q in steps) {
      final out = img.encodeJpg(im, quality: q);
      if (out.length <= limit) return out;
    }
    if (im.width < 800) return img.encodeJpg(im, quality: 50);
    im = img.copyResize(im, width: (im.width * 0.85).round(), interpolation: img.Interpolation.average);
  }
}
