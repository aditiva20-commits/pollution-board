import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../api.dart';
import '../demo.dart';
import '../edition.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets/common.dart';
import 'sample_detail.dart';

class LabScreen extends StatefulWidget {
  const LabScreen({super.key});
  @override
  State<LabScreen> createState() => _LabScreenState();
}

class _LabScreenState extends State<LabScreen> {
  final _code = TextEditingController();
  List<Json> _recent = [];
  bool _loading = true;
  Object? _error;

  bool get _canScan => Demo.on || Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _recent.isEmpty;
      _error = null;
    });
    try {
      final r = await Api.I.getList('/samples?mode=${Edition.evidenceMode}');
      if (mounted) setState(() => _recent = r);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(String code) async {
    final c = code.trim().toUpperCase();
    if (c.isEmpty) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => SampleScreen(code: c)));
    if (mounted) _load();
  }

  Future<void> _scan() async {
    final code = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const ScannerScreen()));
    if (code == null || !mounted) return;
    var c = code;
    if (code.startsWith('UPPCB1:')) {
      // Protected label QR: only the server can open it.
      try {
        final r = await Api.I.post('/labels/resolve', {'token': code}) as Map;
        c = r['sampleCode'] as String;
        if (r['valid'] != true && mounted) {
          await showDialog<void>(
            context: context,
            builder: (_) => AlertDialog(
              icon: const Icon(Icons.warning_amber_rounded, color: Gov.saffron, size: 36),
              title: const Text('Check this label'),
              content: Text('${r['note'] ?? 'This label is not the current valid label for the sample.'}'),
              actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Open the sample'))],
            ),
          );
        }
      } catch (e) {
        if (mounted) showMsg(context, e, error: true);
        return;
      }
    } else if (!RegExp(r'^[A-Z]{2,5}\d{4}-\d{3,6}-[A-Z]{1,5}\d+$', caseSensitive: false).hasMatch(code)) {
      if (mounted) showMsg(context, 'This is not a Pollution Board label.', error: true);
      return;
    }
    if (!mounted) return;
    _code.text = c;
    _open(c);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PbBar(title: const Text('Receive & verify')),
      body: AsyncBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        builder: () => RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: pagePad(context), children: [
            SectionCard(
              title: 'Find a sample',
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextField(
                  controller: _code,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'Barcode / sample code', hintText: 'e.g. LKO2612-0001-SW1'),
                  onSubmitted: _open,
                ),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: FilledButton(onPressed: () => _open(_code.text), child: const Text('Open'))),
                  if (_canScan) ...[
                    const SizedBox(width: 8),
                    Expanded(child: FilledButton.tonalIcon(onPressed: _scan, icon: const Icon(Icons.qr_code_scanner), label: const Text('Scan'))),
                  ],
                ]),
                if (!_canScan) ...[
                  const SizedBox(height: 6),
                  Text('Tip: a USB barcode scanner types the code into the box above.', style: TextStyle(color: Theme.of(context).hintColor)),
                ],
              ]),
            ),
            Text('Recently sealed in your region', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            if (_recent.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Nothing sealed yet.')),
            for (final s in _recent)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text(s['sampleCode'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${s['testName']} · ${s['site']}\nSealed ${fmtDate(s['sealedAt'])} by ${s['officer']}'),
                  isThreeLine: true,
                  trailing: s['received'] == null
                      ? const StatusChip('Not received', Colors.blueGrey)
                      : StatusChip('Seal ${s['received']}', s['received'] == 'intact' ? Colors.green.shade700 : Colors.red),
                  onTap: () => _open(s['sampleCode'] as String),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});
  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  // Full-HD analysis (default is ~640 px): thin printed barcodes need the detail.
  MobileScannerController? _ctlOrNull;
  MobileScannerController get _ctl => _ctlOrNull ??= MobileScannerController(
        formats: const [BarcodeFormat.qrCode, BarcodeFormat.code128], // QR labels; Code128 for labels printed before the change
        cameraResolution: const Size(1920, 1080),
        detectionSpeed: DetectionSpeed.normal,
      );
  bool _done = false;
  bool _torch = false;
  double _zoom = 0;

  @override
  void dispose() {
    _ctlOrNull?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: PbBar(title: const Text('Scan sample barcode'), actions: [
          IconButton(
            tooltip: 'Torch',
            icon: Icon(_torch ? Icons.flash_on : Icons.flash_off),
            onPressed: () async {
              await _ctl.toggleTorch();
              setState(() => _torch = !_torch);
            },
          ),
        ]),
        body: Stack(children: [
          if (Demo.on) const Positioned.fill(child: DemoScene(seed: 5)) else MobileScanner(
            controller: _ctl,
            onDetect: (capture) {
              final v = capture.barcodes.firstOrNull?.rawValue?.trim();
              if (v == null || v.isEmpty || _done) return;
              _done = true;
              Navigator.pop(context, v);
            },
          ),
          Center(
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 3), borderRadius: BorderRadius.circular(12)),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              color: Colors.black54,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text(
                  'Hold the phone 10–20 cm away with the QR inside the box. '
                  'Use zoom and the torch if needed. Hold still for a moment.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white),
                ),
                Row(children: [
                  const Icon(Icons.zoom_out, color: Colors.white),
                  Expanded(
                    child: Slider(
                      value: _zoom,
                      onChanged: (v) {
                        setState(() => _zoom = v);
                        _ctl.setZoomScale(v);
                      },
                    ),
                  ),
                  const Icon(Icons.zoom_in, color: Colors.white),
                ]),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Can’t scan? Type the code printed under the barcode', style: TextStyle(color: Colors.white)),
                ),
              ]),
            ),
          ),
        ]),
      );
}
