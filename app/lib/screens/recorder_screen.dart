import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api.dart';
import '../config.dart';
import '../services/evidence.dart';
import '../services/location_service.dart';
import '../services/pending_uploads.dart';
import '../services/printer_service.dart';
import '../session.dart';
import '../util.dart';
import '../widgets/reprint_dialog.dart';

class _Ev {
  final DateTime at;
  final String text;
  _Ev(this.at, this.text);
}

class _Seg {
  final String path;
  final int startMs, endMs;
  final DateTime startedAt;
  _Seg(this.path, this.startMs, this.endMs, this.startedAt);
}

/// Continuous in-app recording while the sample is collected, sealed and labelled.
/// Printing the labels happens from this screen, so the video never stops.
class RecorderScreen extends StatefulWidget {
  final Json sub;
  final Json? reprint; // set when recording an approved reprint / relabelling
  const RecorderScreen({super.key, required this.sub, this.reprint});
  @override
  State<RecorderScreen> createState() => _RecorderScreenState();
}

class _RecorderScreenState extends State<RecorderScreen> with WidgetsBindingObserver {
  CameraController? _cam;
  bool _recording = false, _starting = true, _printing = false, _finishing = false, _uploadFailed = false;
  Future<void>? _pausing;
  String? _error, _status;
  final _sw = Stopwatch();
  int _segStartMs = 0;
  DateTime _segStartedAt = DateTime.now();
  Timer? _tick, _flushTimer;
  final _overlay = <_Ev>[];
  final _queue = <Json>[];
  final _segments = <_Seg>[];
  final _checks = <String, bool>{};
  final _issued = <String>{};
  final _labels = <(String, Uint8List)>[];
  GeoFix? _videoGeo;

  bool get _isReprint => widget.reprint != null;
  String get _subId => widget.sub['id'] as String;
  String get _code => widget.sub['sampleCode'] as String;
  List<String> get _needed => _isReprint ? (widget.reprint!['copies'] as List).cast<String>() : const ['H', 'V'];
  Map<String, String> get _checklist => _isReprint ? AppConfig.reprintChecklist : AppConfig.sealChecklist;
  bool get _canStop => _recording && !_printing && _needed.every(_issued.contains) && _checklist.keys.every((k) => _checks[k] == true);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_isReprint) {
      _issued.addAll((widget.reprint!['printedCopies'] as List? ?? const []).cast<String>());
    } else {
      for (final p in (widget.sub['prints'] as List).cast<Map>()) {
        if (p['reprintNo'] == 0 && p['status'] == 'sent') _issued.add(p['copy'] as String);
      }
    }
    WakelockPlus.enable();
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _flushTimer?.cancel();
    _cam?.dispose();
    WakelockPlus.disable();
    super.dispose();
  }

  // ───────── camera ─────────
  Future<void> _initCamera() async {
    final cams = await availableCameras();
    if (cams.isEmpty) throw Exception('No camera found on this device');
    final cam = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
    // 480p at ~1.2 Mbit/s ≈ 9 MB per minute: clear enough to read labels, small enough for field uploads.
    var c = CameraController(cam, ResolutionPreset.medium, enableAudio: true, videoBitrate: 1200000, audioBitrate: 64000);
    try {
      await c.initialize();
    } catch (_) {
      await c.dispose();
      c = CameraController(cam, ResolutionPreset.medium, enableAudio: false, videoBitrate: 1200000); // no microphone / permission
      await c.initialize();
    }
    _cam = c;
  }

  Future<void> _beginSegment() async {
    final c = _cam!;
    if (Platform.isIOS) await c.prepareForVideoRecording();
    await c.startVideoRecording();
    _recording = true;
    _segStartMs = _sw.elapsedMilliseconds;
    _segStartedAt = DateTime.now();
  }

  Future<void> _start() async {
    try {
      await _initCamera();
      _sw.start();
      await _beginSegment();
      _event('recording_started', _isReprint ? 'REPRINT #${widget.reprint!['seqNo']} RECORDING STARTED' : 'RECORDING STARTED');
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
      _flushTimer = Timer.periodic(const Duration(seconds: 5), (_) => _flushEvents());
      LocationService.current(timeout: const Duration(seconds: 25)).then((g) {
        _videoGeo = g;
        _event('video_gps', 'GPS ${g.lat.toStringAsFixed(5)}, ${g.lng.toStringAsFixed(5)} ±${g.accuracy.round()} m${g.mocked ? ' MOCK' : ''}');
      }).catchError((Object e) {
        _event('video_gps_failed', 'GPS unavailable during video');
      });
    } catch (e) {
      _error = 'Could not start recording: $e';
    }
    if (mounted) setState(() => _starting = false);
  }

  Future<void> _endSegment() async {
    final c = _cam;
    if (c == null || !_recording) return;
    _recording = false;
    try {
      final f = await c.stopVideoRecording();
      _segments.add(_Seg(f.path, _segStartMs, _sw.elapsedMilliseconds, _segStartedAt));
    } catch (e) {
      _event('segment_lost', 'VIDEO SEGMENT COULD NOT BE SAVED');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_finishing || _starting) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive || state == AppLifecycleState.hidden) {
      if (Platform.isWindows) {
        if (state == AppLifecycleState.hidden) _event('app_background', 'APP WINDOW HIDDEN');
        return;
      }
      if (_recording && _pausing == null) {
        _event('app_background', 'LEFT APP – SEGMENT SAVED');
        _pausing = () async {
          await _endSegment();
          final c = _cam;
          _cam = null;
          await c?.dispose();
          _pausing = null;
          if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) await _resume();
        }();
        if (mounted) setState(() {});
      }
    } else if (state == AppLifecycleState.resumed && _pausing == null && _cam == null && !_recording) {
      _resume();
    }
  }

  Future<void> _resume() async {
    try {
      await _initCamera();
      await _beginSegment();
      _event('recording_resumed', 'BACK IN APP – NEW SEGMENT');
    } catch (e) {
      _error = 'Camera could not restart: $e';
    }
    if (mounted) setState(() {});
  }

  // ───────── custody events ─────────
  void _event(String type, String text, {bool send = true}) {
    _overlay.add(_Ev(DateTime.now(), text));
    if (send) {
      _queue.add({'type': type, 'message': text, 'clientAt': DateTime.now().toUtc().toIso8601String(), 'videoOffsetMs': _sw.elapsedMilliseconds});
    }
    if (mounted) setState(() {});
  }

  Future<void> _flushEvents() async {
    if (_queue.isEmpty) return;
    final batch = List<Json>.from(_queue);
    _queue.clear();
    try {
      await Api.I.post('/subs/$_subId/events', {'events': batch});
    } catch (_) {
      _queue.insertAll(0, batch);
    }
  }

  // ───────── printing ─────────
  Future<void> _print() async {
    if (!PrinterService.I.ready) {
      showMsg(context, 'No printer selected', error: true);
      return;
    }
    setState(() => _printing = true);
    for (final copy in _needed.where((c) => !_issued.contains(c)).toList()) {
      Json res;
      try {
        res = Json.from(await Api.I.post('/subs/$_subId/prints', {
          'copy': copy,
          'printer': PrinterService.I.name,
          'videoOffsetMs': _sw.elapsedMilliseconds,
          if (_isReprint) 'reprintId': widget.reprint!['id'],
        }) as Map);
      } on ApiException catch (e) {
        if (e.code == 'already_printed') {
          _issued.add(copy);
          _event('label', 'LABEL $copy WAS ALREADY ISSUED', send: false);
          continue;
        }
        if (mounted) showMsg(context, e, error: true);
        break;
      }
      final label = Json.from(res['label'] as Map);
      try {
        final png = await PrinterService.I.printLabel(label);
        _issued.add(copy);
        _labels.add((copy, png));
        _event('label', '${_isReprint ? 'REPRINT ' : ''}LABEL $copy PRINTED', send: false);
      } catch (e) {
        try {
          await Api.I.post('/subs/$_subId/prints/${res['printId']}/failed', {'reason': e.toString()});
        } catch (_) {}
        _event('label_failed', 'LABEL $copy PRINT FAILED', send: false);
        if (mounted) showMsg(context, 'Print failed: $e. Fix the printer and tap Print again.', error: true);
        break;
      }
    }
    if (mounted) setState(() => _printing = false);
  }

  // ───────── finish ─────────
  Future<void> _stopAndSeal() async {
    setState(() {
      _finishing = true;
      _status = 'Saving video…';
    });
    _event('recording_stopped', _isReprint ? 'STOPPED – NEW LABEL APPLIED' : 'STOPPED – SAMPLE SEALED');
    await _endSegment();
    _tick?.cancel();
    _sw.stop();
    await WakelockPlus.disable();
    await _flushEvents();
    final kind = _isReprint ? 'reprint_video' : 'video';
    for (var i = 0; i < _segments.length; i++) {
      final s = _segments[i];
      final ext = s.path.contains('.') ? s.path.substring(s.path.lastIndexOf('.')) : '.mp4';
      final path = await Evidence.keep(s.path, '${kind}_${_subId}_${DateTime.now().millisecondsSinceEpoch}_$i$ext');
      final sha = await Evidence.sha256OfFile(path);
      await PendingUploads.I.addFile({
        'subId': _subId,
        'kind': kind,
        'path': path,
        'sha256': sha,
        'mime': ext.toLowerCase() == '.mov' ? 'video/quicktime' : 'video/mp4',
        'capturedAt': s.startedAt.toUtc().toIso8601String(),
        'durationMs': s.endMs - s.startMs,
        if (_isReprint) 'reprintId': widget.reprint!['id'],
        'meta': {'segment': i + 1, 'segments': _segments.length, 'offsetMs': s.startMs},
      });
    }
    await PendingUploads.I.addFinal(_isReprint
        ? {'subId': _subId, 'type': 'reprint', 'reprintId': widget.reprint!['id']}
        : {
            'subId': _subId,
            'type': 'seal',
            'body': {'checklist': _checks, if (_videoGeo != null) 'videoGps': _videoGeo!.toJson()},
          });
    await _upload();
  }

  Future<void> _upload() async {
    setState(() {
      _status = 'Uploading evidence… keep the app open';
      _uploadFailed = false;
    });
    try {
      await PendingUploads.I.flushSub(_subId);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _status = null;
          _uploadFailed = true;
          _error = 'Video is saved safely on this device but could not be uploaded yet: $e';
        });
      }
    }
  }

  Future<void> _cancel() async {
    if (_finishing) return;
    final ok = await confirm(context, 'Cancel recording?',
        'This video will be discarded. Labels already printed stay recorded and will need supervisor approval to print again.',
        ok: 'Discard video', danger: true);
    if (!ok || !mounted) return;
    _event('recording_cancelled', 'RECORDING CANCELLED BY OFFICER');
    await _endSegment();
    await _flushEvents();
    for (final s in _segments) {
      try {
        await File(s.path).delete();
      } catch (_) {}
    }
    if (mounted) Navigator.pop(context, false);
  }

  // ───────── UI ─────────
  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_finishing) _cancel();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(child: _finishing ? _finishingView() : _recordingView()),
      ),
    );
  }

  Widget _finishingView() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (_status != null) ...[
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(_status!, style: const TextStyle(color: Colors.white, fontSize: 16), textAlign: TextAlign.center),
            ],
            if (_uploadFailed) ...[
              const Icon(Icons.cloud_off, color: Colors.orange, size: 48),
              const SizedBox(height: 12),
              Text(_error ?? '', style: const TextStyle(color: Colors.white), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: _upload, icon: const Icon(Icons.refresh), label: const Text('Retry upload')),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Close – upload later from the home screen', style: TextStyle(color: Colors.white70)),
              ),
            ],
          ]),
        ),
      );

  Widget _recordingView() {
    final c = _cam;
    final now = DateTime.now();
    final g = _videoGeo != null ? _videoGeo!.toJson() : widget.sub['gps'] as Map?;
    final user = Session.I.user ?? const {};
    const band = TextStyle(color: Colors.white, fontSize: 13);
    return Column(children: [
      Expanded(
        flex: 11,
        child: Stack(fit: StackFit.expand, children: [
          if (c != null && c.value.isInitialized)
            Center(child: CameraPreview(c))
          else
            Center(
              child: _error != null
                  ? Padding(padding: const EdgeInsets.all(16), child: Text(_error!, style: const TextStyle(color: Colors.white), textAlign: TextAlign.center))
                  : const CircularProgressIndicator(),
            ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              color: Colors.black54,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(children: [
                Icon(Icons.fiber_manual_record, color: _recording && now.second.isEven ? Colors.red : Colors.red.shade900, size: 18),
                const SizedBox(width: 6),
                Text(_recording ? 'REC ${fmtDur(_sw.elapsed)}' : (_pausing != null ? 'PAUSED' : 'NOT RECORDING'),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                const Spacer(),
                Flexible(child: Text(_code, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
              ]),
            ),
          ),
          Positioned(
            left: 8,
            right: 8,
            bottom: 66,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final e in _overlay.length > 4 ? _overlay.sublist(_overlay.length - 4) : _overlay)
                Container(
                  margin: const EdgeInsets.only(top: 3),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  color: const Color(0xDDC8202A),
                  child: Text('${fmtClock(e.at)}  ${e.text}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12.5)),
                ),
            ]),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              color: Colors.black54,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('GPS ${fmtGeo(g)}', style: band),
                Text('${fmtDate(now)}:${now.second.toString().padLeft(2, '0')}', style: band),
                Text('${Session.I.name} · ${user['empCode'] ?? ''} · ${_isReprint ? 'REPRINT #${widget.reprint!['seqNo']}' : widget.sub['testName']}', style: band),
              ]),
            ),
          ),
        ]),
      ),
      Expanded(
        flex: 10,
        child: Theme(
          data: ThemeData(brightness: Brightness.dark, useMaterial3: true, colorSchemeSeed: const Color(0xFF0B6E4F)),
          child: ListView(padding: const EdgeInsets.fromLTRB(14, 10, 14, 16), children: [
            Text('Keep recording. Labels print from here and the video does not stop.', style: TextStyle(color: Colors.white.withValues(alpha: 0.8))),
            const SizedBox(height: 10),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(52)),
              onPressed: _recording && !_printing && !_needed.every(_issued.contains) ? _print : null,
              icon: _printing ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.print),
              label: Text(_printing
                  ? 'Printing…'
                  : _needed.every(_issued.contains)
                      ? 'Labels printed ✓'
                      : '${_isReprint ? 'Print approved reprint' : 'Generate & print seal labels'} (${_needed.where((c) => !_issued.contains(c)).join(' + ')})'),
            ),
            if (_labels.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(children: [
                for (final (copy, png) in _labels)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Column(children: [
                        Container(color: Colors.white, padding: const EdgeInsets.all(3), child: Image.memory(png)),
                        Text('Label $copy', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      ]),
                    ),
                  ),
              ]),
            ],
            const SizedBox(height: 8),
            for (final e in _checklist.entries)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _checks[e.key] == true,
                onChanged: _recording
                    ? (v) {
                        _checks[e.key] = v == true;
                        _event('checklist', '${v == true ? '✓' : '✗'} ${e.value}');
                      }
                    : null,
                title: Text(e.value, style: const TextStyle(color: Colors.white)),
              ),
            if (!_isReprint)
              OutlinedButton.icon(
                onPressed: _recording && _issued.isNotEmpty
                    ? () async {
                        final ok = await requestReprintDialog(context, _subId, videoOffsetMs: _sw.elapsedMilliseconds);
                        if (ok) _event('reprint_requested', 'REPRINT REQUESTED', send: false);
                      }
                    : null,
                icon: const Icon(Icons.report_problem_outlined),
                label: const Text('A printed label is damaged'),
              ),
            const SizedBox(height: 10),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _canStop ? _stopAndSeal : null,
              icon: const Icon(Icons.stop_circle_outlined),
              label: Text(_isReprint ? 'Stop & finish reprint' : 'Stop & seal sample'),
            ),
            const SizedBox(height: 6),
            TextButton(onPressed: _cancel, child: const Text('Cancel recording')),
          ]),
        ),
      ),
    ]);
  }
}
