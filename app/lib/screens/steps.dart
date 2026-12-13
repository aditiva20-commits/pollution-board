import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../config.dart';
import '../demo.dart';
import '../services/evidence.dart';
import '../services/location_service.dart';
import '../services/pending_uploads.dart';
import '../services/printer_service.dart';
import '../session.dart';
import '../util.dart';
import '../widgets/common.dart';
import 'recorder_screen.dart';
import 'settings_screen.dart';

// ───────────────────────────── 1. Details ─────────────────────────────
class DetailsStep extends StatefulWidget {
  final Json sub;
  final void Function(Json) onSaved;
  final VoidCallback onRelease;
  const DetailsStep({super.key, required this.sub, required this.onSaved, required this.onRelease});
  @override
  State<DetailsStep> createState() => _DetailsStepState();
}

class _DetailsStepState extends State<DetailsStep> {
  final _form = GlobalKey<FormState>();
  late final List<Map> _defs = (widget.sub['testFields'] as List).cast<Map>();
  late final Map<String, TextEditingController> _c = {
    for (final f in _defs) f['key'] as String: TextEditingController(text: (widget.sub['fields'] as Map)[f['key']]?.toString() ?? ''),
  };
  late final _remarks = TextEditingController(text: widget.sub['remarks'] as String? ?? '');
  bool _busy = false;
  // A few questions at a time, so the officer never has to scroll through a long form.
  static const _perPage = 4;
  int _part = 0;
  int get _parts => (_defs.length / _perPage).ceil().clamp(1, 99);

  Future<void> _pickDateTime(TextEditingController c, String type) async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: now, firstDate: DateTime(now.year - 2), lastDate: DateTime(now.year + 1));
    if (d == null || !mounted) return;
    String two(int n) => n.toString().padLeft(2, '0');
    var text = '${d.year}-${two(d.month)}-${two(d.day)}';
    if (type == 'datetime') {
      final t = await showTimePicker(context: context, initialTime: TimeOfDay.now());
      if (t == null) return;
      text += ' ${two(t.hour)}:${two(t.minute)}';
    }
    setState(() => c.text = text);
  }

  Widget _input(Map f) {
    final key = f['key'] as String;
    final required = f['required'] != false;
    final label = '${f['label']}${required ? ' *' : ''}';
    String? validator(String? v) => required && (v ?? '').trim().isEmpty ? '${f['label']} is required' : null;
    switch (f['type']) {
      case 'select':
        final opts = (f['options'] as List).cast<String>();
        final cur = _c[key]!.text;
        return DropdownButtonFormField<String>(
          value: opts.contains(cur) ? cur : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: [for (final o in opts) DropdownMenuItem(value: o, child: Text(o))],
          onChanged: (v) => _c[key]!.text = v ?? '',
          validator: validator,
        );
      case 'date':
      case 'datetime':
        return TextFormField(
          controller: _c[key],
          readOnly: true,
          decoration: InputDecoration(labelText: label, suffixIcon: const Icon(Icons.event)),
          onTap: () => _pickDateTime(_c[key]!, f['type'] as String),
          validator: validator,
        );
      case 'number':
        return TextFormField(
          controller: _c[key],
          keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
          decoration: InputDecoration(labelText: label),
          validator: (v) => validator(v) ?? ((v ?? '').trim().isNotEmpty && double.tryParse(v!.trim()) == null ? 'Enter a number' : null),
        );
      default:
        return TextFormField(controller: _c[key], decoration: InputDecoration(labelText: label), validator: validator);
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    // fields of earlier parts were checked when leaving them; make sure none required is empty
    final missing = _defs.where((f) => f['required'] != false && _c[f['key']]!.text.trim().isEmpty).toList();
    if (missing.isNotEmpty) {
      setState(() => _part = _defs.indexOf(missing.first) ~/ _perPage);
      return showMsg(context, '${missing.first['label']} is required', error: true);
    }
    setState(() => _busy = true);
    try {
      final r = await Api.I.put('/subs/${widget.sub['id']}/details', {
        'fields': {for (final e in _c.entries) e.key: e.value.text.trim()},
        'remarks': _remarks.text.trim(),
      });
      widget.onSaved(Json.from(r as Map));
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _form,
      child: SectionCard(
        title: '${widget.sub['testName']} details',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_parts > 1) ...[
            Row(children: [
              Text('Part ${_part + 1} of $_parts', style: const TextStyle(color: Color(0xFFF26A1B), fontWeight: FontWeight.w800)),
              const SizedBox(width: 10),
              Expanded(child: LinearProgressIndicator(value: (_part + 1) / _parts, minHeight: 5, borderRadius: BorderRadius.circular(3))),
            ]),
            const SizedBox(height: 14),
          ],
          for (final f in _defs.skip(_part * _perPage).take(_perPage))
            Padding(key: ValueKey(f['key']), padding: const EdgeInsets.only(bottom: 12), child: _input(f)),
          if (_part == _parts - 1)
            TextFormField(controller: _remarks, maxLines: 3, decoration: const InputDecoration(labelText: 'Remarks / field observations (colour, odour, weather…)')),
          const SizedBox(height: 14),
          Row(children: [
            if (_part > 0) ...[
              Expanded(child: OutlinedButton(onPressed: () => setState(() => _part--), child: const Text('Back'))),
              const SizedBox(width: 10),
            ],
            Expanded(
              flex: 2,
              child: _part < _parts - 1
                  ? FilledButton(
                      onPressed: () {
                        if (_form.currentState!.validate()) setState(() => _part++);
                      },
                      child: const Text('Next'))
                  : FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save & continue')),
            ),
          ]),
          const SizedBox(height: 8),
          TextButton(onPressed: widget.onRelease, child: const Text('Release this test for another officer')),
        ]),
      ),
    );
  }
}

// ───────────────────────────── 2. Location ─────────────────────────────
class LocationStep extends StatefulWidget {
  final Json sub;
  final void Function(Json) onSaved;
  final VoidCallback onBack;
  const LocationStep({super.key, required this.sub, required this.onSaved, required this.onBack});
  @override
  State<LocationStep> createState() => _LocationStepState();
}

class _LocationStepState extends State<LocationStep> {
  bool _busy = false;
  String? _msg;

  Future<void> _capture() async {
    setState(() {
      _busy = true;
      _msg = 'Reading GPS… stand still at the sample point';
    });
    try {
      final fix = await LocationService.current();
      if (fix.accuracy > AppConfig.gpsMaxAccuracyM) {
        setState(() => _msg = 'GPS accuracy is ±${fix.accuracy.round()} m – too weak. Move to open sky and capture again.');
        return;
      }
      if (fix.mocked && mounted) {
        await confirm(context, 'Mock location detected', 'This device reports a simulated (mock) location. It will be flagged on the sample record.', ok: 'Understood');
      }
      final r = await Api.I.put('/subs/${widget.sub['id']}/location', fix.toJson());
      _msg = null;
      widget.onSaved(Json.from(r as Map));
    } catch (e) {
      if (mounted) setState(() => _msg = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.sub['gps'] as Map?;
    return SectionCard(
      title: 'Sample point location',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Stand where the sample is taken. The position is read from this device’s GPS and cannot be typed in.'),
        const SizedBox(height: 12),
        if (g != null) ...[
          KV('Coordinates', fmtGeo(g)),
          KV('Captured', fmtDate(g['capturedAt'])),
          if (g['mocked'] == true) const FlagBox('Mock location reported by the device'),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.map_outlined),
              label: const Text('Open in maps'),
              onPressed: () => launchUrl(Uri.parse('https://www.google.com/maps?q=${g['lat']},${g['lng']}'), mode: LaunchMode.externalApplication),
            ),
          ),
        ],
        if (_msg != null) FlagBox(_msg!),
        const SizedBox(height: 6),
        FilledButton.icon(
          onPressed: _busy ? null : _capture,
          icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.my_location),
          label: Text(g == null ? 'Capture GPS location' : 'Capture again'),
        ),
        const SizedBox(height: 8),
        TextButton(onPressed: widget.onBack, child: const Text('Back to details')),
      ]),
    );
  }
}

// ───────────────────────────── 3. Photos ─────────────────────────────
class PhotosStep extends StatefulWidget {
  final Json sub;
  final void Function(Json) onChanged;
  final VoidCallback onNext, onBack;
  const PhotosStep({super.key, required this.sub, required this.onChanged, required this.onNext, required this.onBack});
  @override
  State<PhotosStep> createState() => _PhotosStepState();
}

class _PhotosStepState extends State<PhotosStep> with WidgetsBindingObserver {
  CameraController? _cam;
  String? _camError;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCam();
  }

  Future<void> _initCam() async {
    if (Demo.on) return;
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) throw Exception('No camera found on this device');
      final cam = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
      final c = CameraController(cam, ResolutionPreset.max, enableAudio: false);
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() {
        _cam = c;
        _camError = null;
      });
    } catch (e) {
      if (mounted) setState(() => _camError = 'Camera unavailable: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (Demo.on || Platform.isWindows) return;
    final c = _cam;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      if (c != null) {
        _cam = null;
        c.dispose();
        if (mounted) setState(() {});
      }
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

  List<Map> get _photos => (widget.sub['media'] as List).cast<Map>().where((m) => m['kind'] == 'photo').toList();

  Future<void> _snap() async {
    final c = _cam;
    if (c == null || !c.value.isInitialized || c.value.isTakingPicture) return;
    setState(() => _busy = true);
    final s = widget.sub;
    final subId = s['id'] as String;
    try {
      final pic = await c.takePicture();
      final bytes = await pic.readAsBytes();
      final now = DateTime.now();
      final n = _photos.length + 1;
      final path = await Evidence.stampPhoto(bytes, [
        '${s['sampleCode']} · photo $n',
        'GPS ${fmtGeo(s['gps'] as Map?)}',
        '${fmtDate(now)}:${now.second.toString().padLeft(2, '0')} · ${Session.I.name} (${Session.I.user?['empCode']})',
      ], 'photo_${subId}_${now.millisecondsSinceEpoch}.jpg');
      try {
        await File(pic.path).delete();
      } catch (_) {}
      final sha = await Evidence.sha256OfFile(path);
      try {
        await Api.I.upload(subId: subId, kind: 'photo', path: path, sha256: sha, mime: 'image/jpeg', capturedAt: now, meta: {'index': n});
        try {
          await File(path).delete();
        } catch (_) {}
      } on ApiException catch (e) {
        if (!e.isNetwork) rethrow;
        await PendingUploads.I.addFile({'subId': subId, 'kind': 'photo', 'path': path, 'sha256': sha, 'mime': 'image/jpeg', 'capturedAt': now.toUtc().toIso8601String(), 'meta': {'index': n}});
        if (mounted) showMsg(context, 'No network – photo saved on this device and will upload later', error: true);
      }
      widget.onChanged(await Api.I.getMap('/subs/$subId'));
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(Map p) async {
    if (!await confirm(context, 'Remove photo?', 'The removal is recorded in the custody log.', ok: 'Remove', danger: true)) return;
    try {
      widget.onChanged(Json.from(await Api.I.delete('/subs/${widget.sub['id']}/media/${p['id']}') as Map));
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final photos = _photos;
    final c = _cam;
    return SectionCard(
      title: 'Photos at the sample point',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Take ${AppConfig.minPhotos} to ${AppConfig.maxPhotos} photos: the site, the sampling point and the sample before packing. Each is full resolution (up to 3 MB), stamped with sample code, GPS and time, and fingerprinted (SHA-256).'),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            color: Colors.black,
            height: 340,
            child: Demo.on
                ? const DemoScene(seed: 2)
                : c != null && c.value.isInitialized
                ? Center(child: CameraPreview(c))
                : Center(child: _camError != null ? Padding(padding: const EdgeInsets.all(16), child: Text(_camError!, style: const TextStyle(color: Colors.white))) : const CircularProgressIndicator()),
          ),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _busy || (c == null && !Demo.on) || photos.length >= AppConfig.maxPhotos ? null : _snap,
          icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.photo_camera),
          label: Text(photos.length >= AppConfig.maxPhotos ? 'Maximum ${AppConfig.maxPhotos} photos taken' : 'Capture photo (${photos.length}/${AppConfig.maxPhotos})'),
        ),
        const SizedBox(height: 12),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          children: [
            for (final p in photos)
              Stack(fit: StackFit.expand, children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: EvidenceImage(p['id'] as String),
                ),
                Positioned(
                  top: 2,
                  right: 2,
                  child: IconButton.filled(iconSize: 18, visualDensity: VisualDensity.compact, onPressed: () => _delete(p), icon: const Icon(Icons.close)),
                ),
              ]),
          ],
        ),
        if (photos.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('No photos yet.')),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: widget.onBack, child: const Text('Back'))),
          const SizedBox(width: 10),
          Expanded(child: FilledButton(onPressed: photos.length >= AppConfig.minPhotos ? widget.onNext : null, child: const Text('Continue to video'))),
        ]),
      ]),
    );
  }
}

// ───────────────────────────── 4. Video & seal ─────────────────────────────
class VideoStep extends StatelessWidget {
  final Json sub;
  final VoidCallback onDone, onBack;
  const VideoStep({super.key, required this.sub, required this.onDone, required this.onBack});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const PrinterPanel(),
      SectionCard(
        title: 'Video: collect, seal and label',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('The video records from inside this app and must not stop until the barcode labels are on the sealed sample. '
              'Printing happens inside the app, so recording continues while labels print.'),
          const SizedBox(height: 10),
          for (final (i, t) in const [
            'Connect the portable printer (above).',
            'Start recording and take the sample on camera.',
            'Pack and seal the sample on camera.',
            'Tap “Print seal labels” – labels H and V print; the video keeps running.',
            'Apply label H horizontally and label V vertically across the seal, tick the checklist, then Stop & seal.',
          ].indexed)
            Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('${i + 1}. $t')),
          const SizedBox(height: 12),
          ListenableBuilder(
            listenable: PrinterService.I,
            builder: (context, _) => FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700, minimumSize: const Size.fromHeight(54)),
              onPressed: PrinterService.I.ready
                  ? () async {
                      final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => RecorderScreen(sub: sub)));
                      if (ok == true && context.mounted) showMsg(context, 'Sample sealed');
                      onDone();
                    }
                  : null,
              icon: const Icon(Icons.fiber_manual_record),
              label: Text(PrinterService.I.ready ? 'Start recording' : 'Select a printer first'),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(onPressed: onBack, child: const Text('Back to photos')),
        ]),
      ),
    ]);
  }
}
