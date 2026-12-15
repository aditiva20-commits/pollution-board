import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../config.dart';
import '../demo.dart';
import '../services/location_service.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets/common.dart';
import 'photo_capture_screen.dart';

/// Add a collection point: live GPS + a name, then straight to the camera for its photo.
/// [PointScreen.forTest] makes the point a new sample of that test at the establishment.
/// Returns the sample (with the new point) when saved, null when cancelled.
class PointScreen extends StatefulWidget {
  final Json? sub;
  final String? txnId, testCode;
  final String testName;
  final int number;
  PointScreen({super.key, required Json this.sub})
      : txnId = null,
        testCode = null,
        testName = '${sub['testName']}',
        number = (((sub['points'] as List?) ?? const []).length) + 1;
  const PointScreen.forTest({super.key, required String this.txnId, required String this.testCode, required this.testName, required this.number}) : sub = null;
  @override
  State<PointScreen> createState() => _PointScreenState();
}

class _PointScreenState extends State<PointScreen> {
  late final _name = TextEditingController(text: 'Collection point ${widget.number}');
  final _desc = TextEditingController();
  GeoFix? _fix;
  String? _gpsError;
  Timer? _gpsTimer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _readGps();
    if (!Demo.on) _gpsTimer = Timer.periodic(const Duration(seconds: 6), (_) => _readGps());
  }

  @override
  void dispose() {
    _gpsTimer?.cancel();
    super.dispose();
  }

  Future<void> _readGps() async {
    try {
      final f = await LocationService.current(timeout: const Duration(seconds: 20));
      if (mounted) {
        setState(() {
          // keep the most accurate recent fix while the officer stands at the point
          if (_fix == null || f.accuracy <= _fix!.accuracy || DateTime.now().difference(_fix!.at).inSeconds > 30) _fix = f;
          _gpsError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _gpsError = '$e');
    }
  }

  bool get _gpsOk => _fix != null && _fix!.accuracy <= AppConfig.gpsMaxAccuracyM;

  Future<void> _save() async {
    if (!_gpsOk) return showMsg(context, 'Wait for a GPS fix of ±${AppConfig.gpsMaxAccuracyM.round()} m or better', error: true);
    setState(() => _busy = true);
    try {
      final body = {'name': _name.text.trim(), 'description': _desc.text.trim(), 'gps': _fix!.toJson()};
      final sub = Json.from(await (widget.sub != null
          ? Api.I.post('/subs/${widget.sub!['id']}/points', body)
          : Api.I.post('/transactions/${widget.txnId}/test-points', {...body, 'testCode': widget.testCode})) as Map);
      final point = Json.from(((sub['points'] as List).last) as Map);
      if (!mounted) return;
      _gpsTimer?.cancel();
      await takePointPhoto(context, sub, point);
      if (mounted) Navigator.pop(context, sub);
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = _fix;
    return Scaffold(
      appBar: PbBar(title: Text('Collection point ${widget.number} · ${widget.testName}')),
      body: Column(children: [
        const WizardHeader(step: 0, titles: ['Location of the point', 'Photo of the point']),
        Expanded(
          child: ListView(padding: pagePad(context), children: [
            SectionCard(
              title: 'Where is the sample taken?',
              icon: Icons.my_location,
              trailing: f == null
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Pill('LIVE', icon: Icons.circle, bg: _gpsOk ? Gov.greenSoft : Gov.saffronSoft, fg: _gpsOk ? Gov.green : Gov.saffron),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('Stand at the exact spot the sample comes from.', style: TextStyle(color: Gov.muted)),
                const SizedBox(height: 12),
                if (f == null && _gpsError == null) const Text('Reading GPS…'),
                if (_gpsError != null) FlagBox(_gpsError!),
                if (f != null) ...[
                  Text('${f.lat.toStringAsFixed(6)}, ${f.lng.toStringAsFixed(6)}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Gov.navy)),
                  const SizedBox(height: 4),
                  Text('Accuracy ±${f.accuracy.round()} m${f.mocked ? ' · MOCK LOCATION' : ''}',
                      style: TextStyle(color: _gpsOk ? Gov.green : Gov.saffron, fontWeight: FontWeight.w700)),
                  if (!_gpsOk) const Text('Waiting for ±100 m or better – move to open sky.', style: TextStyle(color: Gov.muted, fontSize: 12.5)),
                ],
                Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: _readGps, icon: const Icon(Icons.refresh), label: const Text('Refresh GPS'))),
              ]),
            ),
            SectionCard(
              title: 'Name the point',
              icon: Icons.edit_location_alt_outlined,
              child: Column(children: [
                TextField(controller: _name, decoration: const InputDecoration(labelText: 'Point name', hintText: 'e.g. ETP outlet, Borewell 2, Lawn corner')),
                const SizedBox(height: 12),
                TextField(controller: _desc, maxLines: 2, decoration: const InputDecoration(labelText: 'Landmark / description (optional)')),
              ]),
            ),
          ]),
        ),
        WizardButtons(onNext: _busy ? null : _save, nextLabel: _busy ? 'Saving…' : 'Save & take photo'),
      ]),
    );
  }
}

/// Opens the in-app camera for the photo of one collection point.
Future<bool> takePointPhoto(BuildContext context, Json sub, Map point) async {
  final ok = await Navigator.push<bool>(
    context,
    MaterialPageRoute(
      builder: (_) => PhotoCaptureScreen(
        sub: sub,
        stage: 'point',
        kind: 'point_photo',
        title: 'Point ${point['seq']} · ${point['name']}',
        hint: 'Show the exact spot the sample is taken from, with something recognisable around it.',
        extraMeta: {'pointId': point['id']},
        step: 2,
        of: 2,
      ),
    ),
  );
  return ok == true;
}

/// The collection points of a test: photo, name, GPS; add / re-take / remove.
class CollectionPoints extends StatelessWidget {
  final Json sub;
  final Future<void> Function() reload;
  final bool editable;
  const CollectionPoints({super.key, required this.sub, required this.reload, this.editable = true});

  static bool complete(Json s) {
    final pts = ((s['points'] as List?) ?? const []).cast<Map>();
    return pts.isNotEmpty && pts.every((p) => p['photoId'] != null);
  }

  @override
  Widget build(BuildContext context) {
    final pts = ((sub['points'] as List?) ?? const []).cast<Map>();
    final locked = (sub['prints'] as List? ?? const []).cast<Map>().any((p) => p['status'] == 'sent');
    final canEdit = editable && sub['status'] != 'sealed' && !locked;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (pts.isEmpty)
        const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: Text('Add the spot this sample is taken from – its live location and one photo.',
              style: TextStyle(color: Gov.muted)),
        ),
      for (final p in pts)
        Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: p['photoId'] != null ? Gov.greenSoft : Gov.saffronSoft,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p['photoId'] != null ? const Color(0xFFB7DEC3) : const Color(0xFFF7C9A8)),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 72,
                height: 72,
                child: p['photoId'] != null
                    ? EvidenceImage(p['photoId'] as String, seed: p['seq'] as int)
                    : const ColoredBox(color: Colors.white, child: Icon(Icons.no_photography_outlined, color: Gov.saffron)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p['seq']}. ${p['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                if ((p['description'] ?? '') != '') Text('${p['description']}', style: const TextStyle(fontSize: 13)),
                Text('GPS ${(p['gps']['lat'] as num).toStringAsFixed(6)}, ${(p['gps']['lng'] as num).toStringAsFixed(6)}'
                    '${p['gps']['accuracy'] != null ? ' ±${(p['gps']['accuracy'] as num).round()} m' : ''}',
                    style: const TextStyle(color: Gov.muted, fontSize: 12)),
                if (canEdit)
                  Wrap(spacing: 4, children: [
                    TextButton.icon(
                      onPressed: () async {
                        if (await takePointPhoto(context, sub, p)) await reload();
                      },
                      icon: Icon(p['photoId'] != null ? Icons.refresh : Icons.photo_camera, size: 18),
                      label: Text(p['photoId'] != null ? 'Re-take photo' : 'Take photo'),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: Gov.red),
                      onPressed: () async {
                        if (!await confirm(context, 'Remove ${p['name']}?', 'Its location and photo are removed from this test.', ok: 'Remove')) return;
                        try {
                          await Api.I.delete('/subs/${sub['id']}/points/${p['id']}');
                          await reload();
                        } catch (e) {
                          if (context.mounted) showMsg(context, e, error: true);
                        }
                      },
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('Remove'),
                    ),
                  ]),
              ]),
            ),
          ]),
        ),
      // one collection point per sample; more points of the same test are added on the collection screen
      if (canEdit && pts.isEmpty)
        OutlinedButton.icon(
          onPressed: () async {
            final ok = await Navigator.push<Json>(context, MaterialPageRoute(builder: (_) => PointScreen(sub: sub)));
            if (ok != null) await reload();
          },
          icon: const Icon(Icons.add_location_alt),
          label: const Text('Add collection point'),
        ),
    ]);
  }
}
