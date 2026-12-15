import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../demo.dart';
import '../services/evidence.dart';
import '../services/location_service.dart';
import '../services/pending_uploads.dart';
import '../session.dart';
import '../theme.dart';
import '../util.dart';

/// Full-screen in-app camera for ONE guided evidence photo (photo process).
/// The photo is stamped with sample code, stage, live GPS and time, fingerprinted and uploaded.
/// Returns true when the photo was stored (or queued for upload).
class PhotoCaptureScreen extends StatefulWidget {
  final Json sub;
  final String stage, title, hint;
  final String kind; // photo | lab_photo
  final String? reprintId;
  final Map<String, dynamic> extraMeta; // e.g. {'pointId': …} for a collection point photo
  final int step, of;
  const PhotoCaptureScreen({super.key, required this.sub, required this.stage, required this.title, required this.hint,
      this.kind = 'photo', this.reprintId, this.extraMeta = const {}, this.step = 1, this.of = 1});
  @override
  State<PhotoCaptureScreen> createState() => _PhotoCaptureScreenState();
}

class _PhotoCaptureScreenState extends State<PhotoCaptureScreen> with WidgetsBindingObserver {
  CameraController? _cam;
  String? _error;
  bool _busy = false;
  String? _stage; // what the app is doing after the shutter
  GeoFix? _fix;
  String _gpsText = 'Reading GPS…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCam();
    _readGps();
  }

  Future<void> _readGps() async {
    try {
      final f = await LocationService.current(timeout: const Duration(seconds: 20));
      if (!mounted) return;
      setState(() {
        _fix = f;
        _gpsText = 'GPS ${f.lat.toStringAsFixed(6)}, ${f.lng.toStringAsFixed(6)} ±${f.accuracy.round()} m${f.mocked ? ' · MOCK' : ''}';
      });
    } catch (e) {
      if (mounted) setState(() => _gpsText = 'GPS unavailable – the photo will be flagged');
    }
  }

  Future<void> _initCam() async {
    if (Demo.on) return;
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) throw Exception('No camera found on this device');
      final cam = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
      final c = CameraController(cam, ResolutionPreset.max, enableAudio: false);
      await c.initialize();
      if (!mounted) return c.dispose();
      setState(() => _cam = c);
    } catch (e) {
      if (mounted) setState(() => _error = 'Camera unavailable: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (Demo.on || Platform.isWindows) return;
    if (state == AppLifecycleState.paused) {
      final c = _cam;
      _cam = null;
      c?.dispose();
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.resumed && _cam == null) {
      _initCam();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cam?.dispose();
    super.dispose();
  }

  Future<void> _snap() async {
    final c = _cam;
    if (c == null || !c.value.isInitialized || c.value.isTakingPicture) return;
    setState(() {
      _busy = true;
      _stage = 'Taking photo…';
    });
    final s = widget.sub;
    final subId = s['id'] as String;
    try {
      final pic = await c.takePicture();
      final bytes = await pic.readAsBytes();
      final now = DateTime.now();
      if (mounted) setState(() => _stage = 'Stamping GPS and time…');
      final path = await Evidence.stampPhoto(bytes, [
        '${s['sampleCode']} · ${widget.title}',
        _fix != null ? 'GPS ${_fix!.lat.toStringAsFixed(6)}, ${_fix!.lng.toStringAsFixed(6)} ±${_fix!.accuracy.round()} m' : 'GPS unavailable',
        '${fmtDate(now)}:${now.second.toString().padLeft(2, '0')} · ${Session.I.name} (${Session.I.user?['empCode']})',
      ], '${widget.stage}_${subId}_${now.millisecondsSinceEpoch}.jpg', maxSide: 2560);
      if (mounted) setState(() => _stage = 'Uploading…');
      try {
        await File(pic.path).delete();
      } catch (_) {}
      final sha = await Evidence.sha256OfFile(path);
      final meta = {'stage': widget.stage, if (_fix != null) 'gps': _fix!.toJson(), ...widget.extraMeta};
      try {
        await Api.I.upload(subId: subId, kind: widget.kind, path: path, sha256: sha, mime: 'image/jpeg', capturedAt: now, reprintId: widget.reprintId, meta: meta);
        try {
          await File(path).delete();
        } catch (_) {}
      } on ApiException catch (e) {
        if (!e.isNetwork) rethrow;
        await PendingUploads.I.addFile({'subId': subId, 'kind': widget.kind, 'path': path, 'sha256': sha, 'mime': 'image/jpeg',
          'capturedAt': now.toUtc().toIso8601String(), 'meta': meta, if (widget.reprintId != null) 'reprintId': widget.reprintId});
        if (mounted) showMsg(context, 'No network – photo saved on this device and will upload automatically', error: true);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _stage = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _cam;
    final now = DateTime.now();
    const band = TextStyle(color: Colors.white, fontSize: 12.5);
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(children: [
          Container(
            color: Gov.navyDark,
            padding: const EdgeInsets.fromLTRB(4, 4, 12, 10),
            child: Row(children: [
              IconButton(color: Colors.white, onPressed: _busy ? null : () => Navigator.pop(context, false), icon: const Icon(Icons.close)),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Photo ${widget.step} of ${widget.of}', style: const TextStyle(color: Color(0xFFFFB27A), fontSize: 12, fontWeight: FontWeight.w700)),
                  Text(widget.title, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
                ]),
              ),
              Text(widget.sub['sampleCode'] as String, style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ]),
          ),
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              if (Demo.on)
                const DemoScene(seed: 7)
              else if (c != null && c.value.isInitialized)
                Center(child: CameraPreview(c))
              else
                Center(
                  child: _error != null
                      ? Padding(padding: const EdgeInsets.all(16), child: Text(_error!, style: const TextStyle(color: Colors.white), textAlign: TextAlign.center))
                      : const CircularProgressIndicator(),
                ),
              // framing guide
              IgnorePointer(
                child: Center(
                  child: FractionallySizedBox(
                    widthFactor: 0.82,
                    heightFactor: 0.62,
                    child: DecoratedBox(decoration: BoxDecoration(border: Border.all(color: Colors.white70, width: 2), borderRadius: BorderRadius.circular(16))),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  color: Colors.black54,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_gpsText, style: band),
                    Text('${fmtDate(now)} · ${Session.I.name} · ${Session.I.user?['empCode'] ?? ''}', style: band),
                  ]),
                ),
              ),
            ]),
          ),
          Container(
            color: Gov.navyDark,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(children: [
              Row(children: [
                const Icon(Icons.info_outline, color: Color(0xFFFFB27A), size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text(widget.hint, style: const TextStyle(color: Colors.white, fontSize: 13.5))),
              ]),
              const SizedBox(height: 14),
              GestureDetector(
                onTap: _busy ? null : _snap,
                child: Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 4)),
                  padding: const EdgeInsets.all(5),
                  child: Container(
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: Gov.saffron),
                    child: _busy ? const Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3)) : const Icon(Icons.photo_camera, color: Colors.white, size: 30),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(_stage ?? 'Taken in-app only · stamped · fingerprinted',
                  style: TextStyle(color: _stage != null ? const Color(0xFFFFB27A) : Colors.white60, fontSize: _stage != null ? 14 : 11.5, fontWeight: _stage != null ? FontWeight.w700 : FontWeight.w400)),
            ]),
          ),
        ]),
      ),
    );
  }
}
