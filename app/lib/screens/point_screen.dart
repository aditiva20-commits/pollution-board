import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../config.dart';
import '../demo.dart';
import '../services/location_service.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets/common.dart';

/// Add a collection point to an establishment, one question at a time:
///   1. where (live GPS of the point, a short name)  2. which tests are taken here.
class PointScreen extends StatefulWidget {
  final Json txn;
  const PointScreen({super.key, required this.txn});
  @override
  State<PointScreen> createState() => _PointScreenState();
}

class _PointScreenState extends State<PointScreen> {
  int _page = 0;
  late final _name = TextEditingController(text: 'Collection point ${(((widget.txn['points'] as List?) ?? const []).length) + 1}');
  final _desc = TextEditingController();
  GeoFix? _fix;
  String? _gpsError;
  Timer? _gpsTimer;
  List<Json> _types = [];
  final Set<String> _selected = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _readGps();
    if (!Demo.on) _gpsTimer = Timer.periodic(const Duration(seconds: 6), (_) => _readGps());
    Api.I.getList('/test-types').then((t) {
      if (mounted) setState(() => _types = t);
    }).catchError((Object e) {
      if (mounted) showMsg(context, e, error: true);
    });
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
          // keep the best (most accurate) fix while the officer stands at the point
          if (_fix == null || f.accuracy <= _fix!.accuracy || DateTime.now().difference(_fix!.at).inSeconds > 30) _fix = f;
          _gpsError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _gpsError = '$e');
    }
  }

  bool get _gpsOk => _fix != null && _fix!.accuracy <= AppConfig.gpsMaxAccuracyM;

  Future<void> _create() async {
    setState(() => _busy = true);
    try {
      await Api.I.post('/transactions/${widget.txn['id']}/points', {
        'name': _name.text.trim(),
        'description': _desc.text.trim(),
        'gps': _fix!.toJson(),
        'tests': _selected.toList(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _where() {
    final f = _fix;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionCard(
        title: 'Location of this collection point',
        icon: Icons.my_location,
        trailing: f == null
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Pill('LIVE', icon: Icons.circle, bg: _gpsOk ? Gov.greenSoft : Gov.saffronSoft, fg: _gpsOk ? Gov.green : Gov.saffron),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Stand at the exact place where the samples are taken.', style: TextStyle(color: Gov.muted)),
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
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: _readGps, icon: const Icon(Icons.refresh), label: const Text('Refresh GPS'))),
        ]),
      ),
      SectionCard(
        title: 'Name the point',
        icon: Icons.edit_location_alt_outlined,
        child: Column(children: [
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Point name', hintText: 'e.g. ETP outlet, Borewell 2, Drain behind kitchen')),
          const SizedBox(height: 12),
          TextField(controller: _desc, maxLines: 2, decoration: const InputDecoration(labelText: 'Description / landmark (optional)')),
        ]),
      ),
    ]);
  }

  Widget _tests() => SectionCard(
        title: 'Tests at ${_name.text.trim().isEmpty ? 'this point' : _name.text.trim()}',
        icon: Icons.science_outlined,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Tick every sample to be taken here. Any officer of your region can then perform them.', style: TextStyle(color: Gov.muted)),
          const SizedBox(height: 8),
          if (_types.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
          LayoutBuilder(
            builder: (_, c) {
              final cols = c.maxWidth > 640 ? 2 : 1;
              final w = (c.maxWidth - (cols - 1) * 10) / cols;
              return Wrap(spacing: 10, runSpacing: 8, children: [
                for (final t in _types)
                  SizedBox(
                    width: w,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => setState(() => _selected.contains(t['code']) ? _selected.remove(t['code']) : _selected.add(t['code'] as String)),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: _selected.contains(t['code']) ? Gov.greenSoft : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _selected.contains(t['code']) ? Gov.green : Gov.line),
                        ),
                        child: Row(children: [
                          Icon(_selected.contains(t['code']) ? Icons.check_box : Icons.check_box_outline_blank,
                              color: _selected.contains(t['code']) ? Gov.green : Gov.muted),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(t['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text(t['description'] as String? ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Gov.muted, fontSize: 12.5)),
                            ]),
                          ),
                        ]),
                      ),
                    ),
                  ),
              ]);
            },
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    const titles = ['Where is the collection point?', 'Which tests are taken here?'];
    final site = widget.txn['site'] as Map;
    return Scaffold(
      appBar: PbBar(title: Text('Add collection point · ${site['name']}')),
      body: Column(children: [
        WizardHeader(step: _page, titles: titles),
        Expanded(child: ListView(padding: pagePad(context), children: [if (_page == 0) _where() else _tests()])),
        WizardButtons(
          onBack: _page == 0 ? null : () => setState(() => _page = 0),
          onNext: _busy
              ? null
              : () {
                  if (_page == 0) {
                    if (!_gpsOk) return showMsg(context, 'Wait for a GPS fix of ±${AppConfig.gpsMaxAccuracyM.round()} m or better', error: true);
                    setState(() => _page = 1);
                  } else {
                    if (_selected.isEmpty) return showMsg(context, 'Choose at least one test', error: true);
                    _create();
                  }
                },
          nextLabel: _page == 0 ? 'Next' : (_busy ? 'Creating…' : 'Create point (${_selected.length} test${_selected.length == 1 ? '' : 's'})'),
        ),
      ]),
    );
  }
}
