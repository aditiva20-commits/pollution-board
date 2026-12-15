import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../api.dart';
import '../demo.dart';
import '../services/evidence.dart';
import '../theme.dart';
import '../util.dart';

/// Signature of the witness or of the sample collector, drawn on the screen with a finger.
/// Saved as a PNG on the sample (fingerprinted like every other piece of evidence).
class SignatureField extends StatelessWidget {
  final Json sub;
  final String signer; // witness | collector
  final String title;
  final String? name;
  final Future<void> Function() reload;
  final bool enabled;
  const SignatureField({super.key, required this.sub, required this.signer, required this.title, this.name, required this.reload, this.enabled = true});

  static Map? of(Json sub, String signer) =>
      (sub['media'] as List).cast<Map>().where((m) => m['kind'] == 'signature' && (m['meta'] as Map?)?['signer'] == signer).lastOrNull;

  Future<void> _sign(BuildContext context) async {
    final png = await showDialog<ui.Image>(context: context, barrierDismissible: false, builder: (_) => _PadDialog(title: title, name: name));
    if (png == null || !context.mounted) return;
    try {
      final bytes = (await png.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/sign_${signer}_${DateTime.now().millisecondsSinceEpoch}.png');
      await f.writeAsBytes(bytes, flush: true);
      await Api.I.upload(
        subId: sub['id'] as String,
        kind: 'signature',
        path: f.path,
        sha256: await Evidence.sha256OfFile(f.path),
        mime: 'image/png',
        capturedAt: DateTime.now(),
        source: 'in_app_signature',
        meta: {'signer': signer, if (name != null) 'name': name},
      );
      try {
        await f.delete();
      } catch (_) {}
      await reload();
    } catch (e) {
      if (context.mounted) showMsg(context, e, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = of(sub, signer);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: m != null ? Gov.greenSoft : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: m != null ? const Color(0xFFB7DEC3) : Gov.line),
      ),
      child: Row(children: [
        Container(
          width: 150,
          height: 70,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8), border: Border.all(color: Gov.line)),
          child: m == null
              ? const Center(child: Icon(Icons.draw_outlined, color: Gov.muted))
              : ClipRRect(borderRadius: BorderRadius.circular(8), child: Demo.on ? const _DemoSign() : EvidenceImage(m['id'] as String, fit: BoxFit.contain)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
            if (name != null && name!.isNotEmpty) Text(name!, style: const TextStyle(color: Gov.muted)),
            const SizedBox(height: 4),
            if (enabled)
              m == null
                  ? FilledButton.icon(
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 38), padding: const EdgeInsets.symmetric(horizontal: 14)),
                      onPressed: () => _sign(context),
                      icon: const Icon(Icons.draw, size: 18),
                      label: const Text('Sign'),
                    )
                  : TextButton.icon(onPressed: () => _sign(context), icon: const Icon(Icons.refresh, size: 18), label: const Text('Sign again')),
          ]),
        ),
      ]),
    );
  }
}

class _DemoSign extends StatelessWidget {
  const _DemoSign();
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _InkPainter([
        [for (var i = 0; i < 40; i++) Offset(14 + i * 3.0, 40 + 14 * (i % 7 < 4 ? -1 : 1) * (i % 3) / 2)],
      ]));
}

class _PadDialog extends StatefulWidget {
  final String title;
  final String? name;
  const _PadDialog({required this.title, this.name});
  @override
  State<_PadDialog> createState() => _PadDialogState();
}

class _PadDialogState extends State<_PadDialog> {
  final List<List<Offset>> _strokes = [];
  Size _size = Size.zero;

  Future<void> _save() async {
    final rec = ui.PictureRecorder();
    const scale = 2.0;
    final c = Canvas(rec)..scale(scale);
    c.drawRect(Offset.zero & _size, Paint()..color = Colors.white);
    _InkPainter(_strokes).paint(c, _size);
    final img = await rec.endRecording().toImage((_size.width * scale).round(), (_size.height * scale).round());
    if (mounted) Navigator.pop(context, img);
  }

  @override
  Widget build(BuildContext context) {
    final ink = _strokes.fold<int>(0, (a, s) => a + s.length);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Gov.navy)),
            if (widget.name != null && widget.name!.isNotEmpty) Text(widget.name!, style: const TextStyle(color: Gov.muted)),
            const SizedBox(height: 10),
            AspectRatio(
              aspectRatio: 2.2,
              child: LayoutBuilder(builder: (_, c) {
                _size = Size(c.maxWidth, c.maxHeight);
                return Container(
                  decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Gov.navy, width: 1.5), borderRadius: BorderRadius.circular(10)),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: GestureDetector(
                      onPanStart: (d) => setState(() => _strokes.add([d.localPosition])),
                      onPanUpdate: (d) => setState(() => _strokes.last.add(d.localPosition)),
                      child: CustomPaint(
                        painter: _InkPainter(_strokes),
                        child: _strokes.isEmpty
                            ? const Center(child: Text('Sign here with your finger', style: TextStyle(color: Gov.muted)))
                            : const SizedBox.expand(),
                      ),
                    ),
                  ),
                );
              }),
            ),
            const SizedBox(height: 12),
            Row(children: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              const Spacer(),
              OutlinedButton(onPressed: _strokes.isEmpty ? null : () => setState(_strokes.clear), child: const Text('Clear')),
              const SizedBox(width: 10),
              FilledButton(onPressed: ink < 8 ? null : _save, child: const Text('Save signature')),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _InkPainter extends CustomPainter {
  final List<List<Offset>> strokes;
  _InkPainter(this.strokes);
  @override
  void paint(Canvas c, Size size) {
    final p = Paint()
      ..color = const Color(0xFF0A1847)
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final s in strokes) {
      if (s.length == 1) {
        c.drawCircle(s.first, 1.4, p..style = PaintingStyle.fill);
        p.style = PaintingStyle.stroke;
        continue;
      }
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (var i = 1; i < s.length; i++) {
        final m = Offset((s[i - 1].dx + s[i].dx) / 2, (s[i - 1].dy + s[i].dy) / 2);
        path.quadraticBezierTo(s[i - 1].dx, s[i - 1].dy, m.dx, m.dy);
      }
      path.lineTo(s.last.dx, s.last.dy);
      c.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant _InkPainter old) => true;
}
