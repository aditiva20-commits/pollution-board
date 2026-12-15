import 'package:flutter/material.dart';

import '../api.dart';
import '../config.dart';
import '../services/pending_uploads.dart';
import '../theme.dart';
import '../session.dart';
import '../util.dart';
import '../widgets/common.dart';
import 'sample_detail.dart';
import 'photo_steps.dart';
import 'point_screen.dart';
import 'steps.dart';

/// One sub-transaction (one test sample): the 4-step collection wizard, or the sealed record.
class SubScreen extends StatefulWidget {
  final String subId;
  const SubScreen({super.key, required this.subId});
  @override
  State<SubScreen> createState() => _SubScreenState();
}

class _SubScreenState extends State<SubScreen> {
  Json? _s;
  int? _viewStep;
  bool _loading = true, _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _s == null;
      _error = null;
    });
    try {
      final s = await Api.I.getMap('/subs/${widget.subId}');
      if (mounted) setState(() => _s = s);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _update(Json s, {int? step}) => setState(() {
        _s = s;
        _viewStep = step;
      });

  Future<void> _post(String path) async {
    setState(() => _busy = true);
    try {
      _update(Json.from(await Api.I.post(path) as Map));
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _photoMode => _s?['evidenceMode'] == 'photo';

  // Tests created with the current flow have their own collection points (GPS + photo each) as step 2.
  bool _pointsFlow(Json s) => s['pointsRequired'] == true || ((s['points'] as List?) ?? const []).isNotEmpty;

  int _autoStep(Json s) {
    if ((s['fields'] as Map).isEmpty) return 1;
    if (_pointsFlow(s) ? !CollectionPoints.complete(s) : s['gps'] == null) return 2;
    if (_photoMode) {
      final m = stagePhotoMap(s);
      return labelsIssued(s) || beforeStages.every((st) => m[st.key] != null) ? 4 : 3;
    }
    final photos = (s['media'] as List).where((m) => m['kind'] == 'photo').length;
    if (photos < AppConfig.minPhotos) return 3;
    return 4;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PbBar(title: Text(_s?['sampleCode'] as String? ?? 'Sample')),
      body: AsyncBody(loading: _loading, error: _error, onRetry: _load, builder: _body),
    );
  }

  Widget _body() {
    final s = _s!;
    if (belongsToOtherApp(s)) {
      return ListView(padding: pagePad(context), children: [WrongAppCard(s)]);
    }
    final me = Session.I.userId;
    final officer = s['officer'] as Map?;
    final header = SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${s['txnNo']} · ${(s['site'] as Map)['name']}', style: TextStyle(color: Theme.of(context).hintColor)),
        const SizedBox(height: 2),
        Text('${s['testName']} sample', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
        if (((s['points'] as List?) ?? const []).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(children: [
              const Icon(Icons.place, size: 18, color: Gov.saffron),
              const SizedBox(width: 4),
              Expanded(child: Text('${((s['points'] as List).first as Map)['name']}', style: const TextStyle(fontWeight: FontWeight.w700, color: Gov.navy))),
            ]),
          ),
        const SizedBox(height: 6),
        Row(children: [Expanded(child: Text(s['sampleCode'] as String, style: const TextStyle(fontWeight: FontWeight.w700))), StatusChip.forSub(s)]),
        const SizedBox(height: 8),
        ModeBadge(s['evidenceMode'] as String?),
      ]),
    );
    final pendingBanner = ListenableBuilder(
      listenable: PendingUploads.I,
      builder: (_, __) => !PendingUploads.I.hasFor(widget.subId)
          ? const SizedBox.shrink()
          : Card(
              color: Colors.orange.shade50,
              margin: const EdgeInsets.only(bottom: 12),
              child: ListTile(
                leading: const Icon(Icons.cloud_upload, color: Colors.orange),
                title: const Text('Evidence for this sample is saved on this device but not uploaded yet', style: TextStyle(color: Colors.black87)),
                trailing: PendingUploads.I.busy
                    ? const CircularProgressIndicator()
                    : TextButton(
                        onPressed: () async {
                          try {
                            final r = await PendingUploads.I.flushSub(widget.subId);
                            if (r != null) _update(r);
                            else {
                              await _load();
                            }
                          } catch (e) {
                            if (mounted) showMsg(context, e, error: true);
                          }
                        },
                        child: const Text('Upload'),
                      ),
              ),
            ),
    );

    if (s['status'] == 'sealed') {
      return ListView(padding: pagePad(context), children: [header, pendingBanner, SampleDetailView(sub: s, onChanged: _load)]);
    }
    if (s['status'] == 'open') {
      return ListView(padding: pagePad(context), children: [
        header,
        SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('This test has not been started. Any officer of the region can perform it; you will be recorded as the collecting officer.'),
            const SizedBox(height: 12),
            if (Session.I.isField)
              FilledButton.icon(onPressed: _busy ? null : () => _post('/subs/${widget.subId}/claim'), icon: const Icon(Icons.play_arrow), label: const Text('Start this test'))
            else
              const Text('Only field officers can collect samples.'),
          ]),
        ),
      ]);
    }
    if (officer?['id'] != me) {
      return ListView(padding: pagePad(context), children: [
        header,
        SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Being performed by ${officer?['name']} (${officer?['empCode']}) since ${fmtDate(s['startedAt'])}.'),
            if (Session.I.isSupervisor) ...[
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _busy ? null : () => _post('/subs/${widget.subId}/release'), child: const Text('Release so another officer can take it')),
            ],
          ]),
        ),
      ]);
    }

    final auto = _autoStep(s);
    final step = (_viewStep ?? auto).clamp(1, auto);
    final second = _pointsFlow(s) ? 'Points' : 'Location';
    final names = _photoMode ? ['Details', second, 'Photos', 'Print & seal'] : ['Details', second, 'Photos', 'Video & seal'];
    return ListView(padding: pagePad(context), children: [
      header,
      pendingBanner,
      Row(children: [
        for (var i = 0; i < 4; i++)
          Expanded(
            child: InkWell(
              onTap: i + 1 <= auto ? () => setState(() => _viewStep = i + 1) : null,
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 2),
                padding: const EdgeInsets.only(top: 8, bottom: 6),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(width: 4, color: i + 1 == step ? const Color(0xFFF26A1B) : i + 1 < auto ? const Color(0xFF12803A) : Colors.grey.shade400)),
                ),
                child: Text('${i + 1}. ${names[i]}', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, fontWeight: i + 1 == step ? FontWeight.w800 : FontWeight.w500)),
              ),
            ),
          ),
      ]),
      const SizedBox(height: 12),
      switch (step) {
        1 => DetailsStep(sub: s, onSaved: (n) => _update(n), onRelease: () async {
            await _post('/subs/${widget.subId}/release');
            if (mounted) Navigator.pop(context);
          }),
        2 when _pointsFlow(s) => SectionCard(
            title: 'Collection points',
            icon: Icons.place_outlined,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              CollectionPoints(sub: s, reload: _load),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: () => setState(() => _viewStep = 1), child: const Text('Back'))),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: CollectionPoints.complete(s) ? () => setState(() => _viewStep = 3) : null,
                    child: const Text('Continue'),
                  ),
                ),
              ]),
              if (!CollectionPoints.complete(s))
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Add at least one collection point, each with its photo, to continue.', style: TextStyle(color: Color(0xFF5F6B82), fontSize: 12.5)),
                ),
            ]),
          ),
        2 => LocationStep(sub: s, onSaved: (n) => _update(n), onBack: () => setState(() => _viewStep = 1)),
        3 when _photoMode => StagePhotosStep(sub: s, reload: _load, onNext: () => setState(() => _viewStep = 4), onBack: () => setState(() => _viewStep = 2)),
        3 => PhotosStep(sub: s, onChanged: (n) => _update(n, step: 3), onNext: () => setState(() => _viewStep = 4), onBack: () => setState(() => _viewStep = 2)),
        _ when _photoMode => PhotoSealStep(sub: s, reload: _load, onSealed: (n) => _update(n), onBack: () => setState(() => _viewStep = 3)),
        _ => VideoStep(sub: s, onDone: _load, onBack: () => setState(() => _viewStep = 3)),
      },
    ]);
  }
}
