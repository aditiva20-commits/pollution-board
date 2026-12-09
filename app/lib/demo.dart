import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'api.dart';

/// Screenshot mode (used by the automated screen catalogue): no camera, GPS or Bluetooth hardware is touched
/// and pictures are drawn instead of downloaded. Never switched on in a real build.
class Demo {
  static bool on = false;
}

/// Stand-in for the live camera in screenshot mode: a drawn outdoor scene.
class DemoScene extends StatelessWidget {
  final String? caption;
  final int seed;
  const DemoScene({super.key, this.caption, this.seed = 1});
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _ScenePainter(seed), child: caption == null ? null : Align(
        alignment: Alignment.topCenter,
        child: Container(
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(20)),
          child: Text(caption!, style: const TextStyle(color: Colors.white, fontSize: 12)),
        ),
      ));
}

class _ScenePainter extends CustomPainter {
  final int seed;
  _ScenePainter(this.seed);
  @override
  void paint(Canvas c, Size s) {
    final r = math.Random(seed);
    final sky = Rect.fromLTWH(0, 0, s.width, s.height * 0.55);
    c.drawRect(sky, Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
        colors: [Color(0xFF7FB2E5), Color(0xFFCFE3F3)]).createShader(sky));
    final ground = Rect.fromLTWH(0, s.height * 0.55, s.width, s.height * 0.45);
    c.drawRect(ground, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
        colors: [const Color(0xFF8D7B5A), Color.lerp(const Color(0xFF5E513A), const Color(0xFF3F6B4A), r.nextDouble())!]).createShader(ground));
    // factory block and chimney
    final fx = s.width * (0.08 + r.nextDouble() * 0.3);
    c.drawRect(Rect.fromLTWH(fx, s.height * 0.33, s.width * 0.38, s.height * 0.22), Paint()..color = const Color(0xFF9AA3AE));
    c.drawRect(Rect.fromLTWH(fx + s.width * 0.28, s.height * 0.12, s.width * 0.05, s.height * 0.21), Paint()..color = const Color(0xFF7C8591));
    for (var i = 0; i < 4; i++) {
      c.drawCircle(Offset(fx + s.width * (0.31 + i * 0.04), s.height * (0.1 - i * 0.02)), s.width * (0.03 + i * 0.01), Paint()..color = const Color(0x88FFFFFF));
    }
    // water channel
    final p = Path()..moveTo(0, s.height * 0.8)..quadraticBezierTo(s.width * 0.5, s.height * 0.68, s.width, s.height * 0.78)
      ..lineTo(s.width, s.height * 0.86)..quadraticBezierTo(s.width * 0.5, s.height * 0.78, 0, s.height * 0.9)..close();
    c.drawPath(p, Paint()..color = const Color(0xFF4C6E7F));
    // sample container in front
    final bx = s.width * 0.62, by = s.height * 0.6;
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(bx, by, s.width * 0.14, s.height * 0.22), const Radius.circular(6)), Paint()..color = const Color(0xEEF5F5F5));
    c.drawRect(Rect.fromLTWH(bx + s.width * 0.03, by - s.height * 0.03, s.width * 0.08, s.height * 0.035), Paint()..color = const Color(0xFF1E5AA8));
    c.drawRect(Rect.fromLTWH(bx, by + s.height * 0.08, s.width * 0.14, s.height * 0.05), Paint()..color = const Color(0xFFFFFFFF));
    for (var i = 0; i < 18; i++) {
      c.drawRect(Rect.fromLTWH(bx + 3 + i * s.width * 0.007, by + s.height * 0.088, (i % 3 + 1).toDouble(), s.height * 0.032), Paint()..color = Colors.black87);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// An evidence photo from the server (or a drawn thumbnail in screenshot mode).
class EvidenceImage extends StatelessWidget {
  final String id;
  final BoxFit fit;
  final int seed;
  const EvidenceImage(this.id, {super.key, this.fit = BoxFit.cover, this.seed = 1});
  @override
  Widget build(BuildContext context) {
    if (Demo.on) return DemoScene(seed: id.hashCode ^ seed);
    return Image.network(Api.I.mediaUrl(id), headers: Api.I.authHeader, fit: fit,
        errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black12, child: Center(child: Icon(Icons.image_not_supported))));
  }
}
