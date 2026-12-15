import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../api.dart';
import '../demo.dart';
import '../services/label_jobs.dart';
import '../services/printer_service.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets/common.dart';
import '../session.dart';
import '../widgets/reprint_dialog.dart';
import '../widgets/signature_pad.dart';
import 'photo_capture_screen.dart';
import 'settings_screen.dart';

/// One guided photo of the photo process. Keys must match the server (backend/src/photo.js).
class PhotoStage {
  final String key, title, hint;
  final IconData icon;
  final String? copy; // label photographed in this stage
  const PhotoStage(this.key, this.title, this.hint, this.icon, {this.copy});
}

const beforeStages = [
  PhotoStage('site', 'Site and sampling point', 'Wide shot: the establishment (name board or landmark) and the exact point where the sample is taken.', Icons.factory_outlined),
  PhotoStage('collection', 'Sample being collected', 'The sample going into the container at the sampling point.', Icons.water_drop_outlined),
  PhotoStage('container', 'Filled container, closed', 'Container filled and capped, sampling point still visible behind it.', Icons.science_outlined),
  PhotoStage('sealed', 'Packet sealed – seal number visible', 'Close-up: packet sealed with the tamper-evident seal; the seal number must be readable.', Icons.lock_outline),
];
const afterStages = [
  PhotoStage('label_h', 'Label H applied across the seal', 'Label H stuck horizontally across the seal; barcode readable.', Icons.border_horizontal, copy: 'H'),
  PhotoStage('label_v', 'Label V applied across the seal', 'Label V stuck vertically across the seal; barcode readable.', Icons.border_vertical, copy: 'V'),
  PhotoStage('witness', 'Witness with the sealed sample', 'The witness (occupier / representative) holding or standing next to the sealed, labelled packet.', Icons.person_pin_outlined),
];
const labStages = [
  PhotoStage('lab_packet', 'Packet as received', 'The packet as it arrived – show all sides before opening anything.', Icons.inventory_2_outlined),
  PhotoStage('lab_seal', 'Seal and seal number', 'Close-up of the seal; the seal number must be readable.', Icons.lock_outline),
  PhotoStage('lab_labels', 'Labels H and V', 'Both labels on the packet, barcodes readable.', Icons.qr_code_2),
];
final Map<String, String> stageTitles = {
  for (final s in [...beforeStages, ...afterStages, ...labStages]) s.key: s.title,
  'reprint_applied': 'Reprinted label applied',
};

List<Map> _photos(Json sub, {String kind = 'photo'}) =>
    (sub['media'] as List).cast<Map>().where((m) => m['kind'] == kind && m['reprintId'] == null).toList();

/// Latest photo per stage.
Map<String, Map> stagePhotoMap(Json sub, {String kind = 'photo'}) {
  final out = <String, Map>{};
  for (final m in _photos(sub, kind: kind)) {
    final st = (m['meta'] as Map?)?['stage'];
    if (st is String) out[st] = m;
  }
  return out;
}

bool labelsIssued(Json sub) => (sub['prints'] as List).cast<Map>().any((p) => p['reprintNo'] == 0 && p['status'] == 'sent');
Set<String> issuedCopies(Json sub) =>
    (sub['prints'] as List).cast<Map>().where((p) => p['reprintNo'] == 0 && p['status'] == 'sent').map((p) => p['copy'] as String).toSet();

/// A row for one guided photo: thumbnail (or icon), title, hint, and Take / Re-take.
class StageTile extends StatelessWidget {
  final PhotoStage stage;
  final int number;
  final Map? photo;
  final bool enabled;
  final String? lockedText;
  final VoidCallback onTake;
  const StageTile({super.key, required this.stage, required this.number, required this.photo, required this.enabled, required this.onTake, this.lockedText});
  @override
  Widget build(BuildContext context) {
    final done = photo != null;
    final meta = photo?['meta'] as Map?;
    final dist = meta?['distanceM'];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: done ? Gov.greenSoft : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: done ? const Color(0xFFB7DEC3) : Gov.line),
      ),
      padding: const EdgeInsets.all(10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            width: 76,
            height: 76,
            child: done
                ? EvidenceImage(photo!['id'] as String, seed: number)
                : ColoredBox(color: Gov.navySoft, child: Icon(stage.icon, color: Gov.navy, size: 32)),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: done ? Gov.green : Gov.navy, shape: BoxShape.circle),
                child: done ? const Icon(Icons.check, size: 15, color: Colors.white) : Text('$number', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(stage.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5))),
            ]),
            const SizedBox(height: 4),
            Text(done ? 'Taken ${fmtDate(photo!['capturedAt'] ?? photo!['uploadedAt'])}${dist != null ? ' · $dist m from point' : ''}' : stage.hint,
                style: const TextStyle(color: Gov.muted, fontSize: 12.5)),
            if (!enabled && lockedText != null) ...[
              const SizedBox(height: 4),
              Text(lockedText!, style: const TextStyle(color: Color(0xFFB45309), fontSize: 12, fontWeight: FontWeight.w600)),
            ],
            if (enabled)
              Align(
                alignment: Alignment.centerRight,
                child: done
                    ? TextButton.icon(onPressed: onTake, icon: const Icon(Icons.refresh, size: 18), label: const Text('Re-take'))
                    : FilledButton.icon(
                        style: FilledButton.styleFrom(minimumSize: const Size(0, 38), padding: const EdgeInsets.symmetric(horizontal: 14)),
                        onPressed: onTake,
                        icon: const Icon(Icons.photo_camera, size: 18),
                        label: const Text('Take photo'),
                      ),
              ),
          ]),
        ),
      ]),
    );
  }
}

Future<bool> takeStagePhoto(BuildContext context, Json sub, PhotoStage st, int number, int of, {String kind = 'photo', String? reprintId}) async {
  final ok = await Navigator.push<bool>(
    context,
    MaterialPageRoute(builder: (_) => PhotoCaptureScreen(sub: sub, stage: st.key, title: st.title, hint: st.hint, kind: kind, reprintId: reprintId, step: number, of: of)),
  );
  return ok == true;
}

// ───────────────────────────── 3. Photos before printing ─────────────────────────────
class StagePhotosStep extends StatelessWidget {
  final Json sub;
  final Future<void> Function() reload;
  final VoidCallback onNext, onBack;
  const StagePhotosStep({super.key, required this.sub, required this.reload, required this.onNext, required this.onBack});
  @override
  Widget build(BuildContext context) {
    final map = stagePhotoMap(sub);
    final locked = labelsIssued(sub);
    final done = beforeStages.every((s) => map[s.key] != null);
    return SectionCard(
      title: 'Evidence photos – before sealing',
      icon: Icons.photo_library_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Take each photo in this app at the sampling point. Every photo is stamped with the sample code, live GPS and time, '
            'and fingerprinted. These four must be done before labels can be printed.', style: TextStyle(color: Gov.muted)),
        const SizedBox(height: 12),
        for (final (i, st) in beforeStages.indexed)
          StageTile(
            stage: st,
            number: i + 1,
            photo: map[st.key],
            enabled: !locked,
            lockedText: 'Locked – labels are printed',
            onTake: () async {
              if (await takeStagePhoto(context, sub, st, i + 1, 7)) await reload();
            },
          ),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: onBack, child: const Text('Back'))),
          const SizedBox(width: 10),
          Expanded(child: FilledButton(onPressed: done ? onNext : null, child: const Text('Continue to sealing'))),
        ]),
      ]),
    );
  }
}

// ───────────────────────────── 4. Print, photograph, witness, seal ─────────────────────────────
class PhotoSealStep extends StatefulWidget {
  final Json sub;
  final Future<void> Function() reload;
  final void Function(Json) onSealed;
  final VoidCallback onBack;
  const PhotoSealStep({super.key, required this.sub, required this.reload, required this.onSealed, required this.onBack});
  @override
  State<PhotoSealStep> createState() => _PhotoSealStepState();
}

class _PhotoSealStepState extends State<PhotoSealStep> {
  final _sealNo = TextEditingController();
  final _wName = TextEditingController(), _wDesig = TextEditingController(), _wMobile = TextEditingController();
  final _checks = <String, bool>{};
  final _labels = <(String, Uint8List)>[];
  bool _printing = false, _sealing = false;

  static const checklist = {
    'containerSealed': 'Container closed and packet sealed with the numbered seal',
    'sealNoMatches': 'Seal number typed below matches the seal on the packet',
    'labelHApplied': 'Label H applied horizontally across the seal',
    'labelVApplied': 'Label V applied vertically across the seal',
  };

  Json get s => widget.sub;
  Map? get _openReprint => (s['reprints'] as List).cast<Map>().where((r) => r['status'] == 'pending' || r['status'] == 'approved').firstOrNull;

  Future<void> _print(List<String> copies, {String? reprintId}) async {
    setState(() => _printing = true);
    try {
      final got = await LabelJobs.printCopies(s['id'] as String, copies, reprintId: reprintId);
      _labels.addAll(got);
      if (mounted && got.isNotEmpty) showMsg(context, 'Label ${got.map((e) => e.$1).join(' + ')} printed – apply and photograph ${got.length > 1 ? 'them' : 'it'}');
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      await widget.reload();
      if (mounted) setState(() => _printing = false);
    }
  }

  Future<void> _seal() async {
    setState(() => _sealing = true);
    try {
      final r = await Api.I.post('/subs/${s['id']}/seal', {
        'checklist': {for (final k in checklist.keys) k: _checks[k] == true},
        'sealNo': _sealNo.text.trim(),
        'witness': {'name': _wName.text.trim(), 'designation': _wDesig.text.trim(), 'mobile': _wMobile.text.trim()},
      });
      widget.onSealed(Json.from(r as Map));
      if (mounted) showMsg(context, 'Sample sealed');
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _sealing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final map = stagePhotoMap(s);
    final issued = issuedCopies(s);
    final need = ['H', 'V'].where((c) => !issued.contains(c)).toList();
    final rp = _openReprint;
    final allPhotos = afterStages.every((st) => map[st.key] != null);
    final signed = SignatureField.of(s, 'witness') != null && SignatureField.of(s, 'collector') != null;
    final ready = need.isEmpty && rp == null && allPhotos && signed && _sealNo.text.trim().length >= 3 && _wName.text.trim().length >= 2 && checklist.keys.every((k) => _checks[k] == true);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const PrinterPanel(),
      SectionCard(
        title: '1 · Print seal labels',
        icon: Icons.print_outlined,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Two barcode labels are printed once each: H goes horizontally and V vertically across the seal.', style: TextStyle(color: Gov.muted)),
          const SizedBox(height: 10),
          Row(children: [
            for (final c in ['H', 'V'])
              Expanded(
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: issued.contains(c) ? Gov.greenSoft : Gov.navySoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(children: [
                    Icon(issued.contains(c) ? Icons.check_circle : Icons.label_outline, color: issued.contains(c) ? Gov.green : Gov.navy),
                    const SizedBox(height: 4),
                    Text('Label $c · ${issued.contains(c) ? 'printed' : 'not printed'}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  ]),
                ),
              ),
          ]),
          if (_labels.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(children: [
              for (final (copy, png) in _labels.length > 2 ? _labels.sublist(_labels.length - 2) : _labels)
                Expanded(child: Padding(padding: const EdgeInsets.all(4), child: Column(children: [Image.memory(png), Text('Label $copy', style: const TextStyle(fontSize: 12))]))),
            ]),
          ],
          const SizedBox(height: 10),
          if (need.isNotEmpty)
            ListenableBuilder(
              listenable: PrinterService.I,
              builder: (_, __) => FilledButton.icon(
                onPressed: _printing || !PrinterService.I.ready ? null : () => _print(need),
                icon: _printing ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.print),
                label: Text(PrinterService.I.ready ? 'Generate & print labels (${need.join(' + ')})' : 'Select a printer first'),
              ),
            ),
          if (need.isEmpty && rp == null)
            OutlinedButton.icon(
              onPressed: () async {
                if (await requestReprintDialog(context, s['id'] as String)) await widget.reload();
              },
              icon: const Icon(Icons.report_problem_outlined),
              label: const Text('A label is damaged / did not print'),
            ),
          if (rp != null) ...[
            if (rp['status'] == 'pending')
              FlagBox('Reprint #${rp['seqNo']} of label ${(rp['copies'] as List).join(' + ')} is waiting for supervisor approval. '
                  'Sealing is blocked until it is approved and printed.')
            else
              FilledButton.icon(
                onPressed: _printing ? null : () => _print((rp['copies'] as List).cast<String>().where((c) => !(rp['printedCopies'] as List).contains(c)).toList(), reprintId: rp['id'] as String),
                icon: const Icon(Icons.print),
                label: Text('Print approved reprint #${rp['seqNo']} (${(rp['copies'] as List).join(' + ')})'),
              ),
            TextButton.icon(onPressed: widget.reload, icon: const Icon(Icons.refresh), label: const Text('Check approval status')),
            if (rp['status'] == 'approved' && (rp['copies'] as List).every((c) => (rp['printedCopies'] as List).contains(c)))
              const FlagBox('Reprint printed. Re-take the photo of the new label below, then seal.', ok: true),
          ],
        ]),
      ),
      SectionCard(
        title: '2 · Photograph labels on the seal',
        icon: Icons.photo_camera_outlined,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, st) in afterStages.take(2).indexed)
            StageTile(
              stage: st,
              number: i + 5,
              photo: map[st.key],
              enabled: issued.contains(st.copy),
              lockedText: 'Print label ${st.copy} first',
              onTake: () async {
                if (await takeStagePhoto(context, s, st, i + 5, 7)) await widget.reload();
              },
            ),
        ]),
      ),
      SectionCard(
        title: '3 · Witness',
        icon: Icons.person_outline,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('The occupier or their representative witnesses the sealing and is photographed with the sealed, labelled packet.', style: TextStyle(color: Gov.muted)),
          const SizedBox(height: 12),
          TextField(controller: _wName, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Witness name *', prefixIcon: Icon(Icons.badge_outlined))),
          const SizedBox(height: 10),
          TextField(controller: _wDesig, decoration: const InputDecoration(labelText: 'Designation / relation to the site', prefixIcon: Icon(Icons.work_outline))),
          const SizedBox(height: 10),
          TextField(controller: _wMobile, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Witness mobile', prefixIcon: Icon(Icons.phone_android), prefixText: '+91 ')),
          const SizedBox(height: 12),
          SignatureField(
            sub: s,
            signer: 'witness',
            title: 'Signature of the witness',
            name: _wName.text.trim().isEmpty ? null : _wName.text.trim(),
            reload: widget.reload,
          ),
          const SizedBox(height: 12),
          StageTile(
            stage: afterStages[2],
            number: 7,
            photo: map['witness'],
            enabled: issued.isNotEmpty,
            lockedText: 'Print and apply the labels first',
            onTake: () async {
              if (await takeStagePhoto(context, s, afterStages[2], 7, 7)) await widget.reload();
            },
          ),
        ]),
      ),
      SectionCard(
        title: '4 · Seal number & checklist',
        icon: Icons.fact_check_outlined,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: _sealNo,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.5),
            decoration: const InputDecoration(labelText: 'Tamper-evident seal number *', hintText: 'e.g. TS-448812', prefixIcon: Icon(Icons.lock_outline)),
          ),
          const SizedBox(height: 6),
          const Text('The lab must find the same number on the packet. It cannot be changed after sealing.', style: TextStyle(color: Gov.muted, fontSize: 12.5)),
          const SizedBox(height: 6),
          for (final e in checklist.entries)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _checks[e.key] == true,
              onChanged: (v) => setState(() => _checks[e.key] = v == true),
              title: Text(e.value, style: const TextStyle(fontSize: 14)),
            ),
          const SizedBox(height: 8),
          SignatureField(
            sub: s,
            signer: 'collector',
            title: 'Signature of the sample collector',
            name: '${Session.I.name} (${Session.I.user?['empCode'] ?? ''})',
            reload: widget.reload,
          ),
          if (!signed)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Both signatures (witness and sample collector) are needed to seal.', style: TextStyle(color: Gov.muted, fontSize: 12.5)),
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Gov.green, minimumSize: const Size.fromHeight(54)),
            onPressed: ready && !_sealing ? _seal : null,
            icon: _sealing ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.verified),
            label: const Text('Seal sample'),
          ),
          const SizedBox(height: 6),
          TextButton(onPressed: widget.onBack, child: const Text('Back to photos')),
        ]),
      ),
    ]);
  }
}

/// After sealing: print an approved reprint, photograph the new label on the seal, then close the reprint.
Future<void> photoReprintFlow(BuildContext context, Json sub, Map reprint) async {
  if (!PrinterService.I.ready) {
    showMsg(context, 'Select the label printer first');
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()));
    if (!PrinterService.I.ready || !context.mounted) return;
  }
  final id = reprint['id'] as String;
  final left = (reprint['copies'] as List).cast<String>().where((c) => !(reprint['printedCopies'] as List? ?? const []).contains(c)).toList();
  try {
    if (left.isNotEmpty) await LabelJobs.printCopies(sub['id'] as String, left, reprintId: id);
    if (!context.mounted) return;
    const st = PhotoStage('reprint_applied', 'Reprinted label applied', 'The new label stuck across the seal next to the damaged one; barcode readable.', Icons.label);
    if (!await takeStagePhoto(context, sub, st, 1, 1, reprintId: id)) return;
    await Api.I.post('/reprints/$id/complete');
    if (context.mounted) showMsg(context, 'Reprint completed and recorded');
  } catch (e) {
    if (context.mounted) showMsg(context, e, error: true);
  }
}
