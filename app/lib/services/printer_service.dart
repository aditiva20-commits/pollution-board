import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:permission_handler/permission_handler.dart';
import 'package:printing/printing.dart';

import 'label_renderer.dart';

enum PrinterMode { none, bluetooth, system, preview }

/// Prints labels without leaving the app, so the camera keeps recording.
/// Android/iOS: portable Bluetooth ESC/POS thermal printer. Windows: installed system printer.
class PrinterService extends ChangeNotifier {
  PrinterService._();
  static final PrinterService I = PrinterService._();

  PrinterMode mode = PrinterMode.none;
  String name = '';
  int paperDots = 384; // 58 mm head; 576 for 80 mm
  BluetoothDevice? _device;
  BluetoothCharacteristic? _char;
  Printer? _systemPrinter;
  StreamSubscription<BluetoothConnectionState>? _connSub;

  bool get ready => mode != PrinterMode.none;
  static bool get bluetoothPlatform => Platform.isAndroid || Platform.isIOS;
  String get label => switch (mode) {
        PrinterMode.none => 'No printer selected',
        PrinterMode.bluetooth => 'Bluetooth printer: $name',
        PrinterMode.system => 'Printer: $name',
        PrinterMode.preview => 'Preview only (no printer – testing)',
      };

  void setPaper(int dots) {
    paperDots = dots;
    notifyListeners();
  }

  void usePreview() {
    disconnect();
    mode = PrinterMode.preview;
    name = 'Preview';
    notifyListeners();
  }

  /// Ask for Bluetooth permissions (Android 12+) and make sure the adapter is on.
  Future<void> prepareBluetooth() async {
    if (!bluetoothPlatform) throw Exception('Bluetooth printing is available on Android and iPhone.');
    if (!await FlutterBluePlus.isSupported) throw Exception('Bluetooth is not supported on this device.');
    if (Platform.isAndroid) {
      final r = await [Permission.bluetoothScan, Permission.bluetoothConnect, Permission.locationWhenInUse].request();
      if (r.values.any((s) => s.isPermanentlyDenied)) {
        throw Exception('Bluetooth permission denied. Enable it in Settings > Apps > Pollution Board.');
      }
      try {
        await FlutterBluePlus.turnOn();
      } catch (_) {}
    }
    final state = await FlutterBluePlus.adapterState
        .where((s) => s == BluetoothAdapterState.on)
        .first
        .timeout(const Duration(seconds: 10), onTimeout: () => BluetoothAdapterState.off);
    if (state != BluetoothAdapterState.on) throw Exception('Turn on Bluetooth and try again.');
  }

  Future<void> startScan() async {
    await prepareBluetooth();
    await FlutterBluePlus.startScan(timeout: const Duration(seconds: 10));
  }

  Future<void> stopScan() => FlutterBluePlus.stopScan();

  Future<void> connectBluetooth(BluetoothDevice d) async {
    await stopScan().catchError((_) {});
    await disconnect();
    await d.connect(timeout: const Duration(seconds: 15), autoConnect: false);
    if (Platform.isAndroid) {
      try {
        await d.requestMtu(247);
      } catch (_) {}
    }
    final services = await d.discoverServices();
    BluetoothCharacteristic? best;
    for (final s in services) {
      for (final c in s.characteristics) {
        if (c.properties.writeWithoutResponse) {
          best = c;
          break;
        }
        if (c.properties.write) best ??= c;
      }
      if (best != null && best.properties.writeWithoutResponse) break;
    }
    if (best == null) {
      await d.disconnect();
      throw Exception('This device has no printable channel. Choose the label printer.');
    }
    _device = d;
    _char = best;
    name = d.platformName.isNotEmpty ? d.platformName : d.remoteId.str;
    mode = PrinterMode.bluetooth;
    _connSub = d.connectionState.listen((s) {
      if (s == BluetoothConnectionState.disconnected && mode == PrinterMode.bluetooth) {
        mode = PrinterMode.none;
        _char = null;
        notifyListeners();
      }
    });
    notifyListeners();
  }

  Future<void> pickSystemPrinter(BuildContext context) async {
    final p = await Printing.pickPrinter(context: context, title: 'Choose label printer');
    if (p == null) return;
    await disconnect();
    _systemPrinter = p;
    name = p.name;
    mode = PrinterMode.system;
    notifyListeners();
  }

  Future<void> disconnect() async {
    await _connSub?.cancel();
    _connSub = null;
    final d = _device;
    _device = null;
    _char = null;
    if (d != null) {
      try {
        await d.disconnect();
      } catch (_) {}
    }
    if (mode == PrinterMode.bluetooth) mode = PrinterMode.none;
    notifyListeners();
  }

  /// Renders and prints one label. Returns the PNG used for the on-screen preview.
  Future<Uint8List> printLabel(Map<String, dynamic> label) async {
    final r = await LabelRenderer.render(label, paperDots: paperDots);
    switch (mode) {
      case PrinterMode.none:
        throw Exception('No printer selected');
      case PrinterMode.preview:
        break;
      case PrinterMode.bluetooth:
        final ch = _char;
        if (ch == null) throw Exception('Printer disconnected – reconnect and retry');
        final bytes = await LabelRenderer.escPos(r.printable);
        final noResp = ch.properties.writeWithoutResponse;
        final mtu = _device?.mtuNow ?? 23;
        final chunk = math.max(20, math.min(noResp ? mtu - 3 : 180, 240));
        for (var i = 0; i < bytes.length; i += chunk) {
          await ch.write(bytes.sublist(i, math.min(i + chunk, bytes.length)), withoutResponse: noResp);
          if (noResp) await Future<void>.delayed(const Duration(milliseconds: 12));
        }
        await Future<void>.delayed(const Duration(milliseconds: 400));
      case PrinterMode.system:
        final p = _systemPrinter;
        if (p == null) throw Exception('Choose a printer first');
        final doc = pw.Document();
        final img = pw.MemoryImage(r.png);
        doc.addPage(pw.Page(
          pageFormat: const PdfPageFormat(100 * PdfPageFormat.mm, 48 * PdfPageFormat.mm, marginAll: 1.5 * PdfPageFormat.mm),
          build: (_) => pw.Center(child: pw.Image(img, fit: pw.BoxFit.contain)),
        ));
        final pdf = await doc.save();
        final ok = await Printing.directPrintPdf(printer: p, onLayout: (_) async => pdf, name: label['sampleCode'] as String);
        if (!ok) throw Exception('The printer rejected the job');
    }
    return r.png;
  }
}
