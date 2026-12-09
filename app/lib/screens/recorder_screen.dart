import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api.dart';
import '../demo.dart';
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
  final bool lab; // lab receiving video (no printing; ends with the lab receipt)
  const RecorderScreen({super.key, required this.sub, this.reprint, this.lab = false});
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
  // A reprint asked for during the sealing video: must be approved AND printed before sealing.
  Json? _openReprint;
  final _reprintPrinted = <String>{};
  Timer? _poll;
  // Print failures the server has not heard about yet (e.g. network dropped) – retried until delivered.
  final _unreportedFailures = <Json>[];
  final _labels = <(String, Uint8List)>[];
  GeoFix? _videoGeo;
  // Lab receiving
  String? _labCondition; // intact | damaged
  final _labRemark = TextEditingController();

  bool get _isReprint => widget.reprint != null;
  bool get _isLab => widget.lab;
  String get _videoTag => _isLab ? 'lab' : (_isReprint ? 'reprint' : 'collection');
  String get _subId => widget.sub['id'] as String;
  String get _code => widget.sub['sampleCode'] as String;
  List<String> get _needed => _isLab ? const [] : _isReprint ? (widget.reprint!['copies'] as List).cast<String>() : const ['H', 'V'];
  Map<String, String> get _checklist => _isLab ? AppConfig.labChecklist : _isReprint ? AppConfig.reprintChecklist : AppConfig.sealChecklist;
  bool get _labReady => !_isLab || (_labCondition != null && (_labCondition == 'intact' || _labRemark.text.trim().length >= 5));
  bool get _reprintBlocks {
    final r = _openReprint;
    if (r == null || _isReprint || _isLab) return false;
    if (r['status'] == 'pending') return true;
    return r['status'] == 'approved' && !(r['copies'] as List).cast<String>().every(_reprintPrinted.contains);
  }
  bool get _canStop =>
      _recording && !_printing && _needed.every(_issued.contains) && !_reprintBlocks && _unreportedFailures.isEmpty && _labReady &&
      _checklist.keys.every((k) => _checks[k] == true);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_isLab) {
      // nothing to print at the lab
    } else if (_isReprint) {
      _issued.addAll((widget.reprint!['printedCopies'] as List? ?? const []).cast<String>());
    } else {
      for (final p in (widget.sub['prints'] as List).cast<Map>()) {
        if (p['reprintNo'] == 0 && p['status'] == 'sent') _issued.add(p['copy'] as String);
      }
      _takeOpenReprint(widget.sub);
    }
    if (!Demo.on) WakelockPlus.enable();
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _flushTimer?.cancel();
    _poll?.cancel();
    _cam?.dispose();
    if (!Demo.on) WakelockPlus.disable();
    super.dispose();
  }

  // ───────── camera ─────────
  Future<void> _initCamera() async {
    if (Demo.on) return;
    final cams = await availableCameras();
    if (cams.isEmpty) throw Exception('No camera found on this device');
    final cam = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
    // Evidence standard: 1080p, 30 fps, H.264 (the platform's MP4 encoder), 3 Mbit/s video ≈ 23 MB per minute.
    var c = CameraController(cam, ResolutionPreset.veryHigh, enableAudio: true, fps: 30, videoBitrate: 3000000, audioBitrate: 128000);
    try {
      await c.initialize();
    } catch (_) {
      await c.dispose();
      c = CameraController(cam, ResolutionPreset.veryHigh, enableAudio: false, fps: 30, videoBitrate: 3000000); // no microphone / permission
      await c.initialize();
    }
    _cam = c;
  }

  Future<void> _beginSegment() async {
    if (Demo.on) {
      _recording = true;
      _segStartMs = _sw.elapsedMilliseconds;
      _segStartedAt = DateTime.now();
      return;
    }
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
      _event('recording_started', _isLab ? 'LAB RECEIVING VIDEO STARTED' : _isReprint ? 'REPRINT #${widget.reprint!['seqNo']} RECORDING STARTED' : 'RECORDING STARTED');
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
      _flushTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        _flushEvents();
        _reportFailures();
      });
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
      _queue.add({
        'type': type,
        'message': text,
        'clientAt': DateTime.now().toUtc().toIso8601String(),
        'videoOffsetMs': _sw.elapsedMilliseconds,
        'data': {'video': _videoTag},
      });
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
    await _reportFailures();
    if (_unreportedFailures.isNotEmpty) {
      if (mounted) showMsg(context, 'Waiting for the network to report the failed print. Try again in a moment.', error: true);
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
        _unreportedFailures.add({'printId': res['printId'], 'reason': e.toString().split('\n').first, 'copy': copy});
        _event('label_failed', 'LABEL $copy PRINT FAILED', send: false);
        await _reportFailures();
        if (mounted) {
          showMsg(
              context,
              _unreportedFailures.isEmpty
                  ? 'Label $copy did not print: $e. Fix the printer and tap Print again – no approval needed.'
                  : 'Label $copy did not print and the network is down. Keep recording – Print becomes available again when the network returns.',
              error: true);
        }
        break;
      }
    }
    if (mounted) setState(() => _printing = false);
  }

  /// Tells the server that a label it issued never came out of the printer, so it may be printed again.
  Future<void> _reportFailures() async {
    for (final f in List<Json>.from(_unreportedFailures)) {
      try {
        await Api.I.post('/subs/$_subId/prints/${f['printId']}/failed', {'reason': f['reason']});
        _unreportedFailures.remove(f);
      } on ApiException catch (e) {
        if (e.isNetwork) return; // try again on the next tick
        _unreportedFailures.remove(f); // too late / already reported: a reprint request is needed
        _event('label_failed', 'LABEL ${f['copy']} FAILURE NOT ACCEPTED – REQUEST A REPRINT', send: false);
        if (mounted) showMsg(context, '${e.message}', error: true);
      }
    }
    if (mounted) setState(() {});
  }

  void _takeOpenReprint(Map sub) {
    final list = (sub['reprints'] as List? ?? const []).cast<Map>();
    final open = list.where((r) => r['status'] == 'pending' || r['status'] == 'approved').toList();
    final prev = _openReprint;
    if (open.isEmpty) {
      if (prev != null) {
        final done = list.firstWhere((r) => r['id'] == prev['id'], orElse: () => const {});
        if (done['status'] == 'rejected') {
          _event('reprint_rejected', 'REPRINT #${prev['seqNo']} REJECTED${done['remark'] != null ? ': ${done['remark']}' : ''}', send: false);
        }
      }
      _openReprint = null;
      _poll?.cancel();
      return;
    }
    final r = Json.from(open.last);
    if (prev != null && prev['status'] == 'pending' && r['status'] == 'approved') {
      _event('reprint_approved', 'REPRINT #${r['seqNo']} APPROVED BY ${r['decidedBy'] ?? 'SUPERVISOR'}', send: false);
    }
    _openReprint = r;
    _reprintPrinted.addAll((r['printedCopies'] as List? ?? const []).cast<String>());
    if (r['status'] == 'pending') {
      _poll ??= Timer.periodic(const Duration(seconds: 5), (_) => _refreshReprint());
    } else {
      _poll?.cancel();
      _poll = null;
    }
  }

  Future<void> _refreshReprint() async {
    try {
      final s = await Api.I.getMap('/subs/$_subId');
      _takeOpenReprint(s);
      if (mounted) setState(() {});
    } catch (_) {/* offline: keep waiting */}
  }

  Future<void> _requestReprint() async {
    final ok = await requestReprintDialog(context, _subId, videoOffsetMs: _sw.elapsedMilliseconds);
    if (!ok) return;
    _event('reprint_requested', 'REPRINT REQUESTED – WAITING FOR SUPERVISOR', send: false);
    await _refreshReprint();
  }

  /// Prints the supervisor-approved reprint inside this same sealing video.
  Future<void> _printApprovedReprint() async {
    final r = _openReprint;
    if (r == null) return;
    if (!PrinterService.I.ready) {
      showMsg(context, 'No printer selected', error: true);
      return;
    }
    setState(() => _printing = true);
    for (final copy in (r['copies'] as List).cast<String>().where((c) => !_reprintPrinted.contains(c)).toList()) {
      Json res;
      try {
        res = Json.from(await Api.I.post('/subs/$_subId/prints', {
          'copy': copy,
          'reprintId': r['id'],
          'printer': PrinterService.I.name,
          'videoOffsetMs': _sw.elapsedMilliseconds,
        }) as Map);
      } on ApiException catch (e) {
        if (e.code == 'already_printed') {
          _reprintPrinted.add(copy);
          continue;
        }
        if (mounted) showMsg(context, e, error: true);
        break;
      }
      try {
        final png = await PrinterService.I.printLabel(Json.from(res['label'] as Map));
        _reprintPrinted.add(copy);
        _labels.add(('$copy · reprint #${r['seqNo']}', png));
        _event('label', 'REPRINT #${r['seqNo']} LABEL $copy PRINTED', send: false);
      } catch (e) {
        _unreportedFailures.add({'printId': res['printId'], 'reason': e.toString().split('\n').first, 'copy': copy});
        _event('label_failed', 'REPRINT LABEL $copy PRINT FAILED', send: false);
        await _reportFailures();
        if (mounted) showMsg(context, 'Reprint did not print: $e. Fix the printer and tap Print again.', error: true);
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
    _event('recording_stopped', _isLab ? 'STOPPED – RECEIVED AT LAB, SEAL ${(_labCondition ?? '').toUpperCase()}' : _isReprint ? 'STOPPED – NEW LABEL APPLIED' : 'STOPPED – SAMPLE SEALED');
    await _endSegment();
    _tick?.cancel();
    _sw.stop();
    await WakelockPlus.disable();
    await _flushEvents();
    final kind = _isLab ? 'lab_video' : _isReprint ? 'reprint_video' : 'video';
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
        'meta': {'segment': i + 1, 'segments': _segments.length, 'offsetMs': s.startMs, 'video': _videoTag},
      });
    }
    await PendingUploads.I.addFinal(_isLab
        ? {'subId': _subId, 'type': 'receipt', 'code': _code, 'body': {'condition': _labCondition, 'remark': _labRemark.text.trim()}}
        : _isReprint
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

  Widget _reprintPanel() {
    final r = _openReprint!;
    final copies = (r['copies'] as List).cast<String>();
    final left = copies.where((c) => !_reprintPrinted.contains(c)).toList();
    final box = BoxDecoration(color: const Color(0x22FBB315), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0x88FBB315)));
    if (r['status'] == 'pending') {
      return Container(
        decoration: box,
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Reprint #${r['seqNo']} of label ${copies.join(' + ')} is waiting for supervisor approval. Keep recording – '
                'you can print it here as soon as it is approved.', style: const TextStyle(color: Colors.white)),
          ),
        ]),
      );
    }
    if (left.isEmpty) {
      return Container(
        decoration: box,
        padding: const EdgeInsets.all(12),
        child: Text('✓ Reprint #${r['seqNo']} printed. Apply the new label on camera, then Stop & seal.', style: const TextStyle(color: Colors.white)),
      );
    }
    return FilledButton.icon(
      style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(52)),
      onPressed: _recording && !_printing ? _printApprovedReprint : null,
      icon: const Icon(Icons.print),
      label: Text('Print approved reprint #${r['seqNo']} (${left.join(' + ')})'),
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
              const SizedBox(height: 12),
              ListenableBuilder(
                listenable: PendingUploads.I,
                builder: (_, __) {
                  final p = PendingUploads.I.progress;
                  if (p == null) return const SizedBox.shrink();
                  return Column(children: [
                    LinearProgressIndicator(value: p, minHeight: 6),
                    const SizedBox(height: 6),
                    Text('${PendingUploads.I.currentName} ${(p * 100).round()}% · ${fmtSize(PendingUploads.I.sent)} of ${fmtSize(PendingUploads.I.total)}',
                        style: const TextStyle(color: Colors.white70)),
                  ]);
                },
              ),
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
          if (Demo.on)
            const DemoScene(seed: 3)
          else if (c != null && c.value.isInitialized)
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
                Text('${Session.I.name} · ${user['empCode'] ?? ''} · ${_isLab ? 'LAB RECEIVING' : _isReprint ? 'REPRINT #${widget.reprint!['seqNo']}' : widget.sub['testName']}', style: band),
              ]),
            ),
          ),
        ]),
      ),
      Expanded(
        flex: 10,
        child: Theme(
          data: ThemeData(brightness: Brightness.dark, useMaterial3: true, colorSchemeSeed: const Color(0xFF13286B)),
          child: ListView(padding: const EdgeInsets.fromLTRB(14, 10, 14, 16), children: [
            Text(_isLab ? 'Show the sealed packet and both labels on camera before opening anything.' : 'Keep recording. Labels print from here and the video does not stop.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.8))),
            const SizedBox(height: 10),
            if (!_isLab) FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(52)),
              onPressed: _recording && !_printing && _unreportedFailures.isEmpty && !_needed.every(_issued.contains) ? _print : null,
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
            if (_isLab) ...[
              const SizedBox(height: 6),
              const Text('Seal condition', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'intact', label: Text('Intact'), icon: Icon(Icons.verified)),
                  ButtonSegment(value: 'damaged', label: Text('Damaged'), icon: Icon(Icons.report)),
                ],
                emptySelectionAllowed: true,
                selected: {if (_labCondition != null) _labCondition!},
                onSelectionChanged: _recording
                    ? (v) {
                        _labCondition = v.isEmpty ? null : v.first;
                        if (_labCondition != null) _event('lab_condition', 'SEAL MARKED ${_labCondition!.toUpperCase()}');
                      }
                    : null,
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _labRemark,
                maxLines: 2,
                style: const TextStyle(color: Colors.white),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: _labCondition == 'damaged' ? 'Describe the damage (required)' : 'Remark (optional)',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 6),
            ],
            if (_unreportedFailures.isNotEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('A failed print is waiting for the network to be reported. Keep recording.', style: TextStyle(color: Colors.orangeAccent)),
              ),
            if (!_isReprint && !_isLab && _openReprint == null)
              OutlinedButton.icon(
                onPressed: _recording && _issued.isNotEmpty && !_printing ? _requestReprint : null,
                icon: const Icon(Icons.report_problem_outlined),
                label: const Text('A printed label is damaged / did not print'),
              ),
            if (!_isReprint && !_isLab && _openReprint != null) _reprintPanel(),
            const SizedBox(height: 10),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _canStop ? _stopAndSeal : null,
              icon: const Icon(Icons.stop_circle_outlined),
              label: Text(_isLab ? 'Stop & record receipt' : _isReprint ? 'Stop & finish reprint' : 'Stop & seal sample'),
            ),
            const SizedBox(height: 6),
            TextButton(onPressed: _cancel, child: const Text('Cancel recording')),
          ]),
        ),
      ),
    ]);
  }
}
