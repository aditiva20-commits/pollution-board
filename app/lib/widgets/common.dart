import 'package:flutter/material.dart';

import '../services/code128.dart';

class AppLogo extends StatelessWidget {
  final double size;
  const AppLogo({super.key, this.size = 40});
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.18),
        child: Image.asset('assets/images/logo.png', width: size, height: size, fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => Icon(Icons.eco, size: size, color: Theme.of(context).colorScheme.primary)),
      );
}

class StatusChip extends StatelessWidget {
  final String text;
  final Color color;
  const StatusChip(this.text, this.color, {super.key});

  factory StatusChip.forSub(Map sub) {
    final s = sub['status'];
    if (s == 'sealed') {
      final rec = sub['received'] == true || sub['labReceipt'] != null;
      return StatusChip(rec ? 'Sealed · at lab' : 'Sealed', Colors.green.shade700);
    }
    if (s == 'in_progress') {
      final o = sub['officer'];
      final n = o is Map ? o['name'] : o;
      return StatusChip('In progress${n != null ? ' · $n' : ''}', Colors.orange.shade800);
    }
    return StatusChip('Open', Colors.blueGrey);
  }

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12.5)),
      );
}

class SectionCard extends StatelessWidget {
  final String? title;
  final Widget child;
  final Widget? trailing;
  const SectionCard({super.key, this.title, required this.child, this.trailing});
  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(children: [
                  Expanded(child: Text(title!, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                  if (trailing != null) trailing!,
                ]),
              ),
            child,
          ]),
        ),
      );
}

class KV extends StatelessWidget {
  final String k;
  final String v;
  final bool mono;
  const KV(this.k, this.v, {super.key, this.mono = false});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 130, child: Text(k, style: TextStyle(color: Theme.of(context).hintColor))),
          Expanded(child: SelectableText(v, style: mono ? const TextStyle(fontFamily: 'monospace', fontSize: 12.5) : null)),
        ]),
      );
}

class FlagBox extends StatelessWidget {
  final String text;
  final bool ok;
  const FlagBox(this.text, {super.key, this.ok = false});
  @override
  Widget build(BuildContext context) {
    final c = ok ? Colors.green.shade700 : Colors.orange.shade800;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.1), border: Border(left: BorderSide(color: c, width: 4)), borderRadius: BorderRadius.circular(6)),
      child: Row(children: [
        Icon(ok ? Icons.verified : Icons.warning_amber_rounded, color: c, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ]),
    );
  }
}

class BarcodeView extends StatelessWidget {
  final String code;
  final double height;
  const BarcodeView(this.code, {super.key, this.height = 70});
  @override
  Widget build(BuildContext context) => Container(
        color: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(children: [
          SizedBox(height: height, width: double.infinity, child: CustomPaint(painter: _BarPainter(Code128.widths(code)))),
          const SizedBox(height: 4),
          Text(code, style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w800, letterSpacing: 1)),
        ]),
      );
}

class _BarPainter extends CustomPainter {
  final List<int> widths;
  _BarPainter(this.widths);
  @override
  void paint(Canvas canvas, Size size) {
    final total = widths.fold<int>(0, (a, b) => a + b);
    final m = size.width / total;
    final p = Paint()..color = Colors.black;
    var x = 0.0;
    for (var i = 0; i < widths.length; i++) {
      if (i.isEven) canvas.drawRect(Rect.fromLTWH(x, 0, widths[i] * m + 0.2, size.height), p);
      x += widths[i] * m;
    }
  }

  @override
  bool shouldRepaint(covariant _BarPainter old) => old.widths != widths;
}

/// Full-screen loading / error / content switcher for screens that fetch data.
class AsyncBody extends StatelessWidget {
  final bool loading;
  final Object? error;
  final VoidCallback onRetry;
  final Widget Function() builder;
  const AsyncBody({super.key, required this.loading, required this.error, required this.onRetry, required this.builder});
  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off, size: 48),
            const SizedBox(height: 12),
            Text(error.toString(), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('Retry')),
          ]),
        ),
      );
    }
    return builder();
  }
}
