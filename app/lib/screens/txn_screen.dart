import 'package:flutter/material.dart';

import '../api.dart';
import '../demo.dart';
import '../session.dart';
import '../theme.dart';
import '../util.dart';
import '../widgets/common.dart';
import 'point_screen.dart';
import 'sub_screen.dart';

class TxnScreen extends StatefulWidget {
  final String txnId;
  const TxnScreen({super.key, required this.txnId});
  @override
  State<TxnScreen> createState() => _TxnScreenState();
}

class _TxnScreenState extends State<TxnScreen> {
  Json? _t;
  final Set<String> _openTests = {}; // tests are folded until tapped
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _t == null;
      _error = null;
    });
    try {
      final t = await Api.I.getMap('/transactions/${widget.txnId}');
      if (mounted) setState(() => _t = t);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Add more tests to this establishment (several at once).
  Future<void> _addTests() async {
    List<Json> types;
    try {
      types = await Api.I.getList('/test-types');
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
      return;
    }
    if (!mounted) return;
    final have = ((_t?['subs'] as List?) ?? const []).cast<Map>().map((x) => x['testCode']).toSet();
    final chosen = <String>{};
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 720),
      builder: (c) => StatefulBuilder(
        builder: (c, set) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.75,
          maxChildSize: 0.92,
          builder: (c, scroll) => Column(children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Align(alignment: Alignment.centerLeft, child: Text('Add tests', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Gov.navy))),
            ),
            Expanded(
              child: ListView(controller: scroll, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                for (final t in types)
                  CheckboxListTile(
                    value: have.contains(t['code']) || chosen.contains(t['code']),
                    onChanged: have.contains(t['code']) ? null : (v) => set(() => v == true ? chosen.add(t['code'] as String) : chosen.remove(t['code'])),
                    title: Text(t['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(have.contains(t['code']) ? 'Already added – add its collection points inside the test' : t['description'] as String? ?? '',
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
              ]),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton(
                  onPressed: chosen.isEmpty ? null : () => Navigator.pop(c, true),
                  child: Text('Add ${chosen.length} test${chosen.length == 1 ? '' : 's'}'),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
    if (ok != true) return;
    try {
      await Api.I.post('/transactions/${widget.txnId}/tests', {'tests': chosen.toList()});
      _load();
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PbBar(title: Text(_t?['txnNo'] as String? ?? 'Collection')),
      body: AsyncBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        builder: () {
          final t = _t!;
          if (belongsToOtherApp(t)) return ListView(padding: pagePad(context), children: [WrongAppCard(t)]);
          final site = t['site'] as Map;
          final subs = (t['subs'] as List).cast<Map>();
          // one card per test type; every collection point inside it is its own sample
          final groups = <String, List<Map>>{};
          for (final x in subs) {
            groups.putIfAbsent(x['testCode'] as String, () => []).add(x);
          }
          return RefreshIndicator(
            onRefresh: _load,
            child: ListView(padding: pagePad(context), children: [
              SectionCard(
                title: site['name'] as String,
                icon: Icons.apartment,
                trailing: ModeBadge(t['evidenceMode'] as String?),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  KV('Collection no.', t['txnNo'] as String),
                  KV('Purpose', t['purpose'] as String),
                  KV('Owner / contact', [site['owner'], site['ownerMobile']].where((x) => x != null && x != '').join(' · ')),
                  KV('Location', '${site['village']}, ${site['district']}${(site['address'] ?? '') != '' ? '\n${site['address']}' : ''}'),
                  KV('Created', '${t['createdBy']} · ${fmtDate(t['createdAt'])}'),
                ]),
              ),
              Row(children: [
                Container(width: 4, height: 20, color: Gov.saffron),
                const SizedBox(width: 8),
                Expanded(child: Text('Tests (${groups.length})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: Gov.navy))),
                if (Session.I.isField) TextButton.icon(onPressed: _addTests, icon: const Icon(Icons.add), label: const Text('Add tests')),
              ]),
              const SizedBox(height: 8),
              if (subs.isEmpty)
                Card(
                  color: Gov.saffronSoft,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const Text('No tests yet', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
                      const SizedBox(height: 4),
                      const Text('Choose the tests to perform at this establishment. Then add each collection point inside the test.'),
                      if (Session.I.isField) ...[
                        const SizedBox(height: 12),
                        FilledButton.icon(onPressed: _addTests, icon: const Icon(Icons.add), label: const Text('Add tests')),
                      ],
                    ]),
                  ),
                ),
              for (final e in groups.entries)
                _TestCard(
                  txnId: widget.txnId,
                  testCode: e.key,
                  samples: e.value,
                  open: _openTests.contains(e.key),
                  onToggle: () => setState(() => _openTests.contains(e.key) ? _openTests.remove(e.key) : _openTests.add(e.key)),
                  onChanged: _load,
                ),
            ]),
          );
        },
      ),
    );
  }
}

/// One test type at the establishment, folded by default. Opened: its collection points – each one is
/// a separate sample (own code, details, photos, signatures, seal) – and "Add collection point".
class _TestCard extends StatelessWidget {
  final String txnId;
  final String testCode;
  final List<Map> samples;
  final bool open;
  final VoidCallback onToggle;
  final Future<void> Function() onChanged;
  const _TestCard({required this.txnId, required this.testCode, required this.samples, required this.open, required this.onToggle, required this.onChanged});

  Future<void> _openSample(BuildContext context, String subId) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => SubScreen(subId: subId)));
    await onChanged();
  }

  Future<void> _addPoint(BuildContext context, int number) async {
    final f = samples.first;
    final sub = await Navigator.push<Json>(
      context,
      MaterialPageRoute(builder: (_) => PointScreen.forTest(txnId: txnId, testCode: testCode, testName: '${f['testName']}', number: number)),
    );
    if (sub == null || !context.mounted) {
      await onChanged();
      return;
    }
    // straight into the test at this point
    await _openSample(context, sub['id'] as String);
  }

  @override
  Widget build(BuildContext context) {
    final f = samples.first;
    final pts = samples.where((x) => x['firstPoint'] != null || x['status'] != 'open').toList()
      ..sort((a, b) => '${a['sampleCode']}'.length != '${b['sampleCode']}'.length
          ? '${a['sampleCode']}'.length.compareTo('${b['sampleCode']}'.length)
          : '${a['sampleCode']}'.compareTo('${b['sampleCode']}'));
    final sealed = pts.where((x) => x['status'] == 'sealed').length;
    final canAdd = Session.I.isField;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          onTap: onToggle,
          child: Container(
            decoration: BoxDecoration(
              color: open ? Gov.navySoft : null,
              border: const Border(left: BorderSide(color: Gov.saffron, width: 4)),
            ),
            padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
            child: Row(children: [
              CircleAvatar(
                backgroundColor: open ? Colors.white : Gov.navySoft,
                child: Text('${f['testShort']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Gov.navy)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${f['testName']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Pill('${pts.length} collection point${pts.length == 1 ? '' : 's'}', icon: Icons.place_outlined, bg: Gov.navySoft, fg: Gov.navy),
                    if (pts.isNotEmpty) Pill('$sealed of ${pts.length} sealed', icon: Icons.verified_outlined,
                        bg: sealed == pts.length ? Gov.greenSoft : Gov.saffronSoft, fg: sealed == pts.length ? Gov.green : Gov.saffron),
                    if (samples.any((x) => (x['pendingReprints'] as num? ?? 0) > 0)) StatusChip('Reprint pending', Colors.orange.shade800),
                  ]),
                ]),
              ),
              Icon(open ? Icons.expand_less : Icons.expand_more, color: Gov.navy),
            ]),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (pts.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: Text('No collection point yet. Add each spot where this test is done – every point gets its own location, photo, sample and seal.',
                      style: TextStyle(color: Gov.muted)),
                ),
              for (final (i, x) in pts.indexed) _PointRow(number: i + 1, sample: x, onTap: () => _openSample(context, x['id'] as String)),
              if (canAdd)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: () => _addPoint(context, pts.length + 1),
                  icon: const Icon(Icons.add_location_alt),
                  label: Text(pts.isEmpty ? 'Add collection point' : 'Add another collection point'),
                ),
            ]),
          ),
      ]),
    );
  }
}

/// One collection point of a test = one sample.
class _PointRow extends StatelessWidget {
  final int number;
  final Map sample;
  final VoidCallback onTap;
  const _PointRow({required this.number, required this.sample, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = sample['firstPoint'] as Map?;
    final gps = p?['gps'] as Map?;
    final st = sample['status'];
    final more = ((sample['pointCount'] as num?)?.toInt() ?? 0) - 1;
    final done = st == 'sealed';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: done ? Gov.greenSoft : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: done ? const Color(0xFFB7DEC3) : Gov.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 64,
                height: 64,
                child: p?['photoId'] != null
                    ? EvidenceImage(p!['photoId'] as String, seed: number)
                    : const ColoredBox(color: Gov.navySoft, child: Icon(Icons.place, color: Gov.navy)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('$number. ${p?['name'] ?? 'Collection point'}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                if ((p?['description'] ?? '') != '') Text('${p!['description']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                if (gps != null)
                  Text('GPS ${(gps['lat'] as num).toStringAsFixed(5)}, ${(gps['lng'] as num).toStringAsFixed(5)}'
                      '${gps['accuracy'] != null ? ' ±${(gps['accuracy'] as num).round()} m' : ''}${more > 0 ? ' · +$more more' : ''}',
                      style: const TextStyle(color: Gov.muted, fontSize: 12)),
                const SizedBox(height: 4),
                Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text('${sample['sampleCode']}', style: const TextStyle(color: Gov.navy, fontWeight: FontWeight.w700, fontSize: 12.5)),
                  StatusChip.forSub(sample),
                ]),
              ]),
            ),
            const SizedBox(width: 6),
            Column(children: [
              Icon(done ? Icons.visibility_outlined : st == 'in_progress' ? Icons.play_circle_fill : Icons.play_circle_outline, color: done ? Gov.green : Gov.saffron, size: 30),
              Text(done ? 'View' : 'Test', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: done ? Gov.green : Gov.saffron)),
            ]),
          ]),
        ),
      ),
    );
  }
}
