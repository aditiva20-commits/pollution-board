import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../services/printer_service.dart';
import '../session.dart';
import '../util.dart';
import '../widgets/common.dart';
import '../widgets/proforma_button.dart';
import '../widgets/reprint_dialog.dart';
import '../demo.dart';
import '../theme.dart';
import 'lab_photo_screen.dart';
import 'photo_steps.dart';
import 'recorder_screen.dart';
import 'settings_screen.dart';
import 'video_screen.dart';

/// Loads a sealed sample by barcode (lab / supervisor view).
class SampleScreen extends StatefulWidget {
  final String code;
  const SampleScreen({super.key, required this.code});
  @override
  State<SampleScreen> createState() => _SampleScreenState();
}

class _SampleScreenState extends State<SampleScreen> {
  Json? _s;
  bool _loading = true;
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
      final s = await Api.I.getMap('/samples/${Uri.encodeComponent(widget.code)}');
      if (mounted) setState(() => _s = s);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: PbBar(title: Text(widget.code)),
        body: AsyncBody(
          loading: _loading,
          error: _error,
          onRetry: _load,
          builder: () {
            final s = _s!;
            if (belongsToOtherApp(s)) return ListView(padding: pagePad(context), children: [WrongAppCard(s)]);
            return RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: pagePad(context), children: [
                SectionCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${s['txnNo']} · ${(s['site'] as Map)['name']}, ${(s['site'] as Map)['village']}', style: TextStyle(color: Theme.of(context).hintColor)),
                    Text('${s['testName']} sample', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    StatusChip.forSub(s),
                  ]),
                ),
                if (s['status'] != 'sealed') const FlagBox('This sample has not been sealed yet.') else SampleDetailView(sub: s, onChanged: _load),
              ]),
            );
          },
        ),
      );
}

/// The sealed evidence record: barcode, seal hash, GPS, photos, video, labels, reprints, lab receipt, custody log.
class SampleDetailView extends StatefulWidget {
  final Json sub;
  final Future<void> Function() onChanged;
  const SampleDetailView({super.key, required this.sub, required this.onChanged});
  @override
  State<SampleDetailView> createState() => _SampleDetailViewState();
}

class _SampleDetailViewState extends State<SampleDetailView> {
  Json? _report;
  bool _checking = false;

  Json get s => widget.sub;
  String get code => s['sampleCode'] as String;

  Future<void> _verify() async {
    setState(() => _checking = true);
    try {
      final r = Json.from(await Api.I.post('/samples/${Uri.encodeComponent(code)}/verify') as Map);
      if (mounted) setState(() => _report = r);
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _openPhoto(String id) => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => Scaffold(
            backgroundColor: Colors.black,
            appBar: PbBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
            body: InteractiveViewer(maxScale: 6, child: Center(child: EvidenceImage(id, fit: BoxFit.contain))),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final officer = s['officer'] as Map?;
    final gps = s['gps'] as Map?;
    final media = (s['media'] as List).cast<Map>();
    final photos = media.where((m) => m['kind'] == 'photo').toList();
    final videos = media.where((m) => m['kind'] == 'video').toList();
    final labVideos = media.where((m) => m['kind'] == 'lab_video').toList();
    final videoMs = videos.fold<num>(0, (a, m) => a + ((m['durationMs'] as num?) ?? 0));
    final flags = (s['flags'] as List).cast<String>();
    final lab = s['labReceipt'] as Map?;
    final defs = (s['testFields'] as List).cast<Map>();
    final fields = s['fields'] as Map;
    final reprints = (s['reprints'] as List).cast<Map>();
    final me = Session.I.userId;
    final canReprint = Session.I.isField && (officer?['id'] == me || Session.I.isSupervisor);
    final photoMode = s['evidenceMode'] == 'photo';
    final witness = s['witness'] as Map?;
    final labPhotos = media.where((m) => m['kind'] == 'lab_photo').toList();
    final reprintPhotos = media.where((m) => m['kind'] == 'photo' && m['reprintId'] != null).toList();

    final site = s['site'] as Map;
    final point = s['point'] as Map?;
    String join(List<Object?> xs, [String sep = ' · ']) => xs.where((x) => x != null && '$x'.trim().isNotEmpty).join(sep);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionCard(
        title: 'Site',
        icon: Icons.apartment,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${site['name']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16.5)),
          if ((site['category'] ?? '') != '') Text('${site['category']}', style: const TextStyle(color: Gov.muted)),
          const SizedBox(height: 8),
          KV('Address', join([site['address'], site['village'], site['district']], ', ')),
          KV('Owner / contact', join([site['owner'], site['ownerMobile']])),
          KV('Purpose', '${site['purpose'] ?? '—'}'),
          if (point != null) KV('Collection point', join(['#${point['seq']} ${point['name']}', point['description']], ' – ')),
          KV('Collection', join([s['txnNo'], site['createdAt'] != null ? fmtDate(site['createdAt']) : null])),
          if (site['gps'] != null) KV('Site GPS', fmtGeo(Json.from(site['gps'] as Map))),
        ]),
      ),
      SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Transform.rotate(
              angle: -0.06,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(border: Border.all(color: const Color(0xFFC8202A), width: 3), borderRadius: BorderRadius.circular(6)),
                child: const Text('SEALED', style: TextStyle(color: Color(0xFFC8202A), fontWeight: FontWeight.w900, letterSpacing: 1.5)),
              ),
            ),
            const Spacer(),
            Text(fmtDate(s['sealedAt'])),
          ]),
          const SizedBox(height: 12),
          BarcodeView(code),
          const SizedBox(height: 10),
          ProformaButton(subId: s['id'] as String, code: code),
          const SizedBox(height: 10),
          KV('Collected by', '${officer?['name']} (${officer?['empCode']})'),
          KV('Sample point', fmtGeo(gps)),
          KV('Evidence', photoMode ? 'Photo process · ${photos.length} guided photos' : 'Video process · ${videos.length} segment(s) · ${fmtDur(Duration(milliseconds: videoMs.toInt()))}${s['videoDistanceM'] != null ? ' · ${(s['videoDistanceM'] as num).round()} m from point' : ''}'),
          if (photoMode) KV('Seal number', s['sealNo'] as String? ?? (s['sealNoHidden'] == true ? 'Hidden until the lab enters it' : '—')),
          if (photoMode && witness != null) KV('Witness', [witness['name'], witness['designation'], witness['mobile']].where((x) => x != null && x != '').join(' · ')),
          KV('Seal hash', s['sealHash'] as String? ?? '—', mono: true),
          if (gps != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.map_outlined),
                label: const Text('Open sample point in maps'),
                onPressed: () => launchUrl(Uri.parse('https://www.google.com/maps?q=${gps['lat']},${gps['lng']}'), mode: LaunchMode.externalApplication),
              ),
            ),
        ]),
      ),
      for (final f in flags) FlagBox(f),
      if (lab != null)
        FlagBox('Received at lab by ${lab['by']} · ${fmtDate(lab['at'])} · seal ${lab['condition']}'
            '${lab['sealNoChecked'] != null ? ' · seal no. ${lab['sealNoChecked']} ${lab['sealNoMatch'] == true ? 'matches' : 'DOES NOT MATCH'}' : ''}'
            '${(lab['remark'] ?? '') != '' ? ' – ${lab['remark']}' : ''}', ok: lab['condition'] == 'intact' && lab['sealNoMatch'] != false),
      SectionCard(
        title: 'Integrity check',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('The server re-computes the fingerprints of every photo and video, the sealed record and the hash-chained custody log, and compares them with what was sealed in the field.'),
          const SizedBox(height: 10),
          if (_report != null) ...[
            for (final i in (_report!['items'] as List).cast<Map>())
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(i['ok'] == true ? Icons.check_circle : Icons.cancel, color: i['ok'] == true ? Colors.green : Colors.red),
                title: Text(i['label'] as String),
                subtitle: i['note'] != null ? Text(i['note'] as String, style: const TextStyle(color: Colors.red)) : null,
              ),
            FlagBox(_report!['ok'] == true ? 'Everything matches the field seal.' : 'EVIDENCE DOES NOT MATCH THE SEAL', ok: _report!['ok'] == true),
          ],
          FilledButton.icon(
            onPressed: _checking ? null : _verify,
            icon: _checking ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.verified_user),
            label: const Text('Run integrity check'),
          ),
          if (Session.I.isLab && lab == null && photoMode) ...[
            const SizedBox(height: 10),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Gov.green, minimumSize: const Size.fromHeight(52)),
              icon: const Icon(Icons.photo_camera),
              label: const Text('Receive at lab – photos & seal number'),
              onPressed: () async {
                final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => LabPhotoReceiveScreen(sub: s)));
                if (ok == true && context.mounted) showMsg(context, 'Receipt recorded');
                await widget.onChanged();
              },
            ),
          ],
          if (Session.I.isLab && lab == null && !photoMode) ...[
            const SizedBox(height: 10),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(52)),
              icon: const Icon(Icons.videocam),
              label: const Text('Receive at lab – record video'),
              onPressed: () async {
                final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => RecorderScreen(sub: s, lab: true)));
                if (ok == true && context.mounted) showMsg(context, 'Receipt recorded');
                await widget.onChanged();
              },
            ),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Film the sealed packet and both labels before opening it. The receipt is saved when the video is uploaded.'),
            ),
          ],
        ]),
      ),
      if (!photoMode) SectionCard(
        title: 'Videos',
        child: FilledButton.tonalIcon(
          icon: const Icon(Icons.play_circle_outline),
          label: Text(labVideos.isEmpty
              ? 'Play sealing video (${videos.length} segment${videos.length == 1 ? '' : 's'}) with custody timeline'
              : 'Compare sealing and lab videos side by side'),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => VideoScreen(sub: s))),
        ),
      ),
      for (final (title, list) in [
        (photoMode ? 'Field evidence photos (${photos.length})' : 'Photos (${photos.length})', photos),
        if (reprintPhotos.isNotEmpty) ('Reprint photos (${reprintPhotos.length})', reprintPhotos),
        if (labPhotos.isNotEmpty) ('Lab receiving photos (${labPhotos.length})', labPhotos),
      ])
        SectionCard(
          title: title,
          icon: Icons.photo_library_outlined,
          child: GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: photoMode ? 0.78 : 1,
            children: [
              for (final (i, p) in list.indexed)
                InkWell(
                  onTap: () => _openPhoto(p['id'] as String),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(8), child: EvidenceImage(p['id'] as String, seed: i))),
                    if (photoMode)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(stageTitles[(p['meta'] as Map?)?['stage']] ?? 'Photo', maxLines: 2, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11, height: 1.15, color: Gov.muted)),
                      ),
                  ]),
                ),
            ],
          ),
        ),
      SectionCard(
        title: '${s['testName']} details',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final d in defs) KV(d['label'] as String, '${fields[d['key']] ?? '—'}'),
          if ((s['remarks'] ?? '') != '') KV('Remarks', s['remarks'] as String),
        ]),
      ),
      SectionCard(
        title: 'Labels & reprints',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final p in (s['prints'] as List).cast<Map>())
            Text('• ${(p['reprintNo'] as num) > 0 ? 'Reprint #${p['reprintNo']} – ' : ''}Label ${p['copy']} · ${fmtDate(p['printedAt'])} · ${p['printedBy']}'
                '${p['status'] == 'failed' ? ' · NOT PRINTED (reported failure)' : ''}'),
          const Divider(height: 24),
          if (reprints.isEmpty) const Text('No reprint requests.'),
          for (final r in reprints)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Reprint #${r['seqNo']} · label ${(r['copies'] as List).join(' + ')} · ${(r['status'] as String).toUpperCase()}', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('“${r['reason']}” — ${(r['requestedBy'] as Map)['name']}, ${fmtDate(r['requestedAt'])}'),
                if (r['decidedBy'] != null) Text('${r['status'] == 'rejected' ? 'Rejected' : 'Approved'} by ${r['decidedBy']}${r['remark'] != null ? ' – ${r['remark']}' : ''}'),
                if (r['status'] == 'approved' && ((r['requestedBy'] as Map)['id'] == me || officer?['id'] == me))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: photoMode
                        ? FilledButton.icon(
                            icon: const Icon(Icons.print),
                            label: const Text('Print approved reprint & photograph it'),
                            onPressed: () async {
                              await photoReprintFlow(context, s, r);
                              await widget.onChanged();
                            },
                          )
                        : FilledButton.icon(
                      icon: const Icon(Icons.videocam),
                      label: const Text('Record & print approved reprint'),
                      onPressed: () async {
                        if (!PrinterService.I.ready) {
                          showMsg(context, 'Select the label printer first');
                          await Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()));
                          if (!PrinterService.I.ready || !context.mounted) return;
                        }
                        await Navigator.push(context, MaterialPageRoute(builder: (_) => RecorderScreen(sub: s, reprint: Json.from(r))));
                        await widget.onChanged();
                      },
                    ),
                  ),
              ]),
            ),
          if (canReprint && !reprints.any((r) => r['status'] == 'pending' || r['status'] == 'approved'))
            OutlinedButton.icon(
              icon: const Icon(Icons.report_problem_outlined),
              label: const Text('Label damaged? Request reprint'),
              onPressed: () async {
                if (await requestReprintDialog(context, s['id'] as String)) await widget.onChanged();
              },
            ),
        ]),
      ),
      Card(
        child: ExpansionTile(
          title: Text('Custody log (${(s['events'] as List).length} events)', style: const TextStyle(fontWeight: FontWeight.w700)),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          children: [
            for (final e in (s['events'] as List).cast<Map>())
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('${fmtDate(e['at'])} · ${e['message']}${e['actor'] != null ? ' — ${e['actor']}' : ''}', style: const TextStyle(fontSize: 13)),
              ),
          ],
        ),
      ),
    ]);
  }
}
