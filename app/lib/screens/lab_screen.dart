import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../api.dart';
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

  bool get _canScan => Platform.isAndroid || Platform.isIOS;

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
      final r = await Api.I.getList('/samples');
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
    if (code != null && mounted) {
      _code.text = code;
      _open(code);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Receive & verify')),
      body: AsyncBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        builder: () => RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.all(16), children: [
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
  final _ctl = MobileScannerController(formats: const [BarcodeFormat.code128]);
  bool _done = false;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Scan sample barcode')),
        body: Stack(children: [
          MobileScanner(
            controller: _ctl,
            onDetect: (capture) {
              final v = capture.barcodes.firstOrNull?.rawValue;
              if (v == null || _done) return;
              _done = true;
              Navigator.pop(context, v);
            },
          ),
          Center(
            child: Container(
              width: 300,
              height: 140,
              decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 3), borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ]),
      );
}
