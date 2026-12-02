import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../api.dart';
import '../services/printer_service.dart';
import '../util.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _url = TextEditingController(text: Api.I.baseUrl);
  bool _testing = false;

  Future<void> _saveUrl() async {
    setState(() => _testing = true);
    final old = Api.I.baseUrl;
    try {
      await Api.I.setBaseUrl(_url.text);
      await Api.I.getList('/regions');
      if (mounted) showMsg(context, 'Connected to server');
    } catch (e) {
      await Api.I.setBaseUrl(old);
      if (mounted) showMsg(context, 'Could not reach server: $e', error: true);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        SectionCard(
          title: 'Server',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: _url, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'API address', hintText: 'https://pb.example.gov.in/api')),
            const SizedBox(height: 10),
            FilledButton(onPressed: _testing ? null : _saveUrl, child: Text(_testing ? 'Checking…' : 'Save & test connection')),
          ]),
        ),
        const PrinterPanel(),
      ]),
    );
  }
}

/// Printer selection, reused on the video step before recording starts.
class PrinterPanel extends StatelessWidget {
  const PrinterPanel({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: PrinterService.I,
      builder: (context, _) {
        final p = PrinterService.I;
        return SectionCard(
          title: 'Label printer',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FlagBox(p.label, ok: p.ready),
            if (PrinterService.bluetoothPlatform)
              FilledButton.icon(
                icon: const Icon(Icons.bluetooth_searching),
                label: Text(p.mode == PrinterMode.bluetooth ? 'Change Bluetooth printer' : 'Connect Bluetooth printer'),
                onPressed: () => showModalBottomSheet(context: context, isScrollControlled: true, builder: (_) => const _BleSheet()),
              )
            else
              FilledButton.icon(
                icon: const Icon(Icons.print),
                label: const Text('Choose printer'),
                onPressed: () async {
                  try {
                    await p.pickSystemPrinter(context);
                  } catch (e) {
                    if (context.mounted) showMsg(context, e, error: true);
                  }
                },
              ),
            const SizedBox(height: 8),
            Row(children: [
              const Text('Paper width'),
              const SizedBox(width: 12),
              SegmentedButton<int>(
                segments: const [ButtonSegment(value: 384, label: Text('58 mm')), ButtonSegment(value: 576, label: Text('80 mm'))],
                selected: {p.paperDots},
                onSelectionChanged: (s) => p.setPaper(s.first),
              ),
            ]),
            const SizedBox(height: 4),
            TextButton(onPressed: p.usePreview, child: const Text('No printer – preview labels on screen (testing only)')),
            if (p.mode == PrinterMode.bluetooth) TextButton(onPressed: p.disconnect, child: const Text('Disconnect')),
          ]),
        );
      },
    );
  }
}

class _BleSheet extends StatefulWidget {
  const _BleSheet();
  @override
  State<_BleSheet> createState() => _BleSheetState();
}

class _BleSheetState extends State<_BleSheet> {
  List<ScanResult> _results = [];
  StreamSubscription<List<ScanResult>>? _sub;
  String? _error;
  String? _connecting;

  @override
  void initState() {
    super.initState();
    _sub = FlutterBluePlus.scanResults.listen((r) {
      if (mounted) setState(() => _results = r.where((x) => x.device.platformName.isNotEmpty || x.advertisementData.advName.isNotEmpty).toList()..sort((a, b) => b.rssi.compareTo(a.rssi)));
    });
    _scan();
  }

  Future<void> _scan() async {
    setState(() => _error = null);
    try {
      await PrinterService.I.startScan();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    PrinterService.I.stopScan().catchError((_) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(children: [
          ListTile(
            title: const Text('Nearby Bluetooth devices', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text('Turn the printer on and keep it close'),
            trailing: StreamBuilder<bool>(
              stream: FlutterBluePlus.isScanning,
              builder: (_, s) => s.data == true
                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
                  : IconButton(icon: const Icon(Icons.refresh), onPressed: _scan),
            ),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.all(12), child: FlagBox(_error!)),
          Expanded(
            child: ListView(children: [
              for (final r in _results)
                ListTile(
                  leading: const Icon(Icons.print_outlined),
                  title: Text(r.device.platformName.isNotEmpty ? r.device.platformName : r.advertisementData.advName),
                  subtitle: Text('${r.device.remoteId.str} · signal ${r.rssi} dBm'),
                  trailing: _connecting == r.device.remoteId.str ? const CircularProgressIndicator() : null,
                  onTap: _connecting != null
                      ? null
                      : () async {
                          setState(() => _connecting = r.device.remoteId.str);
                          try {
                            await PrinterService.I.connectBluetooth(r.device);
                            if (context.mounted) Navigator.pop(context);
                          } catch (e) {
                            if (mounted) setState(() => _error = 'Could not connect: $e');
                          } finally {
                            if (mounted) setState(() => _connecting = null);
                          }
                        },
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}
