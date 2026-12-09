import 'package:flutter/material.dart';

import '../api.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets/common.dart';
import 'photo_steps.dart';

/// Lab receiving for photo-process samples: three photos of the packet, the seal number read off the
/// packet (it is not shown to the lab beforehand), seal condition, then the receipt.
class LabPhotoReceiveScreen extends StatefulWidget {
  final Json sub;
  const LabPhotoReceiveScreen({super.key, required this.sub});
  @override
  State<LabPhotoReceiveScreen> createState() => _LabPhotoReceiveScreenState();
}

class _LabPhotoReceiveScreenState extends State<LabPhotoReceiveScreen> {
  late Json _s = widget.sub;
  final _sealNo = TextEditingController();
  final _remark = TextEditingController();
  String? _condition;
  bool _busy = false;

  String get _code => _s['sampleCode'] as String;

  Future<void> _reload() async {
    try {
      final r = await Api.I.getMap('/samples/${Uri.encodeComponent(_code)}');
      if (mounted) setState(() => _s = r);
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    }
  }

  Future<void> _submit() async {
    setState(() => _busy = true);
    try {
      await Api.I.post('/samples/${Uri.encodeComponent(_code)}/receipt', {
        'condition': _condition,
        'remark': _remark.text.trim(),
        'sealNo': _sealNo.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final map = stagePhotoMap(_s, kind: 'lab_photo');
    final photosDone = labStages.every((st) => map[st.key] != null);
    final ready = photosDone && _sealNo.text.trim().length >= 3 && _condition != null && (_condition == 'intact' || _remark.text.trim().length >= 5);
    return Scaffold(
      appBar: PbBar(title: Text('Receive · $_code')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        SectionCard(
          title: '1 · Photograph the packet',
          icon: Icons.photo_camera_outlined,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Before opening anything, take these three photos in the app.', style: TextStyle(color: Gov.muted)),
            const SizedBox(height: 12),
            for (final (i, st) in labStages.indexed)
              StageTile(
                stage: st,
                number: i + 1,
                photo: map[st.key],
                enabled: true,
                onTake: () async {
                  if (await takeStagePhoto(context, _s, st, i + 1, 3, kind: 'lab_photo')) await _reload();
                },
              ),
          ]),
        ),
        SectionCard(
          title: '2 · Seal number on the packet',
          icon: Icons.lock_outline,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Type the number you read on the seal. It is checked against the number recorded at sealing, which is not shown here.',
                style: TextStyle(color: Gov.muted)),
            const SizedBox(height: 12),
            TextField(
              controller: _sealNo,
              textCapitalization: TextCapitalization.characters,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.5),
              decoration: const InputDecoration(labelText: 'Seal number *', prefixIcon: Icon(Icons.pin_outlined)),
            ),
          ]),
        ),
        SectionCard(
          title: '3 · Condition',
          icon: Icons.fact_check_outlined,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'intact', label: Text('Seal intact'), icon: Icon(Icons.verified)),
                ButtonSegment(value: 'damaged', label: Text('Damaged / tampered'), icon: Icon(Icons.report)),
              ],
              emptySelectionAllowed: true,
              selected: {if (_condition != null) _condition!},
              onSelectionChanged: (v) => setState(() => _condition = v.isEmpty ? null : v.first),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _remark,
              maxLines: 2,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: _condition == 'damaged' ? 'Describe the damage (required)' : 'Remark (optional)'),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Gov.green, minimumSize: const Size.fromHeight(54)),
              onPressed: ready && !_busy ? _submit : null,
              icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.assignment_turned_in),
              label: const Text('Record receipt'),
            ),
            const SizedBox(height: 6),
            const Text('If the number does not match, the receipt can only be recorded as damaged / tampered, with a remark.',
                style: TextStyle(color: Gov.muted, fontSize: 12.5)),
          ]),
        ),
      ]),
    );
  }
}
