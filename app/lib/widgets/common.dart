import 'package:flutter/material.dart';

import '../edition.dart';
import '../services/code128.dart';
import '../theme.dart';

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
      return StatusChip(rec ? 'Sealed · at lab' : 'Sealed', Gov.green);
    }
    if (s == 'in_progress') {
      final o = sub['officer'];
      final n = o is Map ? o['name'] : o;
      return StatusChip('In progress${n != null ? ' · $n' : ''}', Gov.saffron);
    }
    return StatusChip('Open', Gov.muted);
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
  final IconData? icon;
  const SectionCard({super.key, this.title, required this.child, this.trailing, this.icon});
  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (title != null)
            Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              decoration: BoxDecoration(
                color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF1B2232) : Gov.navySoft,
                border: const Border(left: BorderSide(color: Gov.saffron, width: 4)),
              ),
              child: Row(children: [
                if (icon != null) ...[Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary), const SizedBox(width: 8)],
                Expanded(child: Text(title!, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: Theme.of(context).colorScheme.primary))),
                if (trailing != null) trailing!,
              ]),
            ),
          Padding(padding: const EdgeInsets.all(16), child: child),
        ]),
      );
}

/// Thin saffron–white–green band used under headers.
class TricolourBar extends StatelessWidget {
  final double height;
  const TricolourBar({super.key, this.height = 4});
  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: const Row(children: [
          Expanded(child: ColoredBox(color: Color(0xFFFF9933))),
          Expanded(child: ColoredBox(color: Colors.white)),
          Expanded(child: ColoredBox(color: Color(0xFF138808))),
        ]),
      );
}

/// Navy app bar with the tricolour band.
class PbBar extends StatelessWidget implements PreferredSizeWidget {
  final Widget? title;
  final List<Widget>? actions;
  final double? titleSpacing;
  final Color? backgroundColor, foregroundColor;
  const PbBar({super.key, this.title, this.actions, this.titleSpacing, this.backgroundColor, this.foregroundColor});
  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 4);
  @override
  Widget build(BuildContext context) => AppBar(
        title: title,
        actions: actions,
        titleSpacing: titleSpacing,
        backgroundColor: backgroundColor,
        foregroundColor: foregroundColor,
        bottom: const PreferredSize(preferredSize: Size.fromHeight(4), child: TricolourBar()),
      );
}

/// Small rounded label, e.g. the edition badge.
class Pill extends StatelessWidget {
  final String text;
  final Color bg, fg;
  final IconData? icon;
  const Pill(this.text, {super.key, this.bg = Gov.saffronSoft, this.fg = Gov.saffron, this.icon});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 13, color: fg), const SizedBox(width: 4)],
          Text(text, style: TextStyle(color: fg, fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 0.3)),
        ]),
      );
}

/// Shows whether a sample uses video or photo evidence.
class ModeBadge extends StatelessWidget {
  final String? mode;
  const ModeBadge(this.mode, {super.key});
  @override
  Widget build(BuildContext context) => mode == 'photo'
      ? const Pill('PHOTO EVIDENCE', icon: Icons.photo_camera, bg: Color(0xFFE7F0FF), fg: Gov.navy)
      : const Pill('VIDEO EVIDENCE', icon: Icons.videocam, bg: Gov.saffronSoft, fg: Gov.saffron);
}

/// A service tile for the home grid.
class ServiceTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final int badge;
  final VoidCallback onTap;
  const ServiceTile(this.icon, this.label, {super.key, this.color = Gov.navy, this.badge = 0, required this.onTap});
  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Badge(
              isLabelVisible: badge > 0,
              label: Text('$badge'),
              child: Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                  border: Border.all(color: color.withValues(alpha: 0.25)),
                ),
                child: Icon(icon, color: color, size: 27),
              ),
            ),
            const SizedBox(height: 8),
            Text(label, textAlign: TextAlign.center, maxLines: 2, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.2)),
          ]),
        ),
      );
}

/// Footer line used on the sign-in and home screens.
class OfficialFooter extends StatelessWidget {
  const OfficialFooter({super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Column(children: [
          const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.lock_outline, size: 14, color: Gov.muted),
            SizedBox(width: 6),
            Text('For official use · Evidence is fingerprinted and tamper-evident', style: TextStyle(color: Gov.muted, fontSize: 11.5)),
          ]),
          const SizedBox(height: 4),
          Text('${Edition.appName} · ${Edition.tagline}', style: const TextStyle(color: Gov.muted, fontSize: 11.5)),
        ]),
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
          SizedBox(width: 124, child: Text(k, style: const TextStyle(color: Gov.muted, fontSize: 13.5))),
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
    final c = ok ? Gov.green : const Color(0xFFD9640F);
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

/// True when a collection/sample belongs to the other app (video vs photo).
bool belongsToOtherApp(Map s) => (s['evidenceMode'] as String? ?? 'video') != Edition.evidenceMode;

/// Shown instead of the process when a sample was created with the other app.
class WrongAppCard extends StatelessWidget {
  final Map s;
  const WrongAppCard(this.s, {super.key});
  @override
  Widget build(BuildContext context) {
    final video = (s['evidenceMode'] as String? ?? 'video') == 'video';
    return Card(
      color: Gov.saffronSoft,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(video ? Icons.videocam_off_outlined : Icons.photo_camera_outlined, color: Gov.saffron),
            const SizedBox(width: 10),
            Expanded(child: Text(video ? 'Video-evidence collection' : 'Photo-evidence collection',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          ]),
          const SizedBox(height: 8),
          Text(video
              ? 'This collection was created in the Pollution Board (video) app and uses video recording. '
                  'This photo app has no video – open it in the Pollution Board app.'
              : 'This collection was created in the Pollution Board Photo app and uses guided photos. '
                  'Open it in the Pollution Board Photo app.'),
        ]),
      ),
    );
  }
}

/// Page padding: 16 on phones; on tablets the content is centred in a readable column (max 860 wide).
EdgeInsets pagePad(BuildContext context, {double max = 860}) {
  final w = MediaQuery.sizeOf(context).width;
  final side = w > max + 32 ? (w - max) / 2 : 16.0;
  return EdgeInsets.fromLTRB(side, 16, side, 24);
}

/// Step indicator for one-question-at-a-time screens.
class WizardHeader extends StatelessWidget {
  final int step;
  final List<String> titles;
  const WizardHeader({super.key, required this.step, required this.titles});
  @override
  Widget build(BuildContext context) => Container(
        color: Colors.white,
        padding: EdgeInsets.fromLTRB(pagePad(context).left, 12, pagePad(context).right, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('Step ${step + 1} of ${titles.length}', style: const TextStyle(color: Gov.saffron, fontWeight: FontWeight.w800, fontSize: 12.5)),
            const SizedBox(width: 10),
            Expanded(child: Text(titles[step], style: const TextStyle(color: Gov.navy, fontWeight: FontWeight.w800, fontSize: 16))),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            for (var i = 0; i < titles.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: Container(
                  height: 5,
                  decoration: BoxDecoration(
                    color: i < step ? Gov.green : i == step ? Gov.saffron : Gov.line,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ],
          ]),
        ]),
      );
}

/// Back / Next bar fixed at the bottom of a step-by-step screen.
class WizardButtons extends StatelessWidget {
  final VoidCallback? onBack, onNext;
  final String nextLabel;
  const WizardButtons({super.key, this.onBack, this.onNext, this.nextLabel = 'Next'});
  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: Gov.line))),
        padding: EdgeInsets.fromLTRB(pagePad(context).left, 10, pagePad(context).right, 10),
        child: SafeArea(
          top: false,
          child: Row(children: [
            if (onBack != null) ...[
              Expanded(child: OutlinedButton.icon(onPressed: onBack, icon: const Icon(Icons.arrow_back), label: const Text('Back'))),
              const SizedBox(width: 12),
            ],
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                onPressed: onNext,
                iconAlignment: IconAlignment.end,
                icon: const Icon(Icons.arrow_forward),
                label: Text(nextLabel),
              ),
            ),
          ]),
        ),
      );
}
