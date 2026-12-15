import 'package:flutter/material.dart';

import '../api.dart';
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
                    value: chosen.contains(t['code']),
                    onChanged: (v) => set(() => v == true ? chosen.add(t['code'] as String) : chosen.remove(t['code'])),
                    title: Text(t['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(t['description'] as String? ?? '', maxLines: 2, overflow: TextOverflow.ellipsis),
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
                Expanded(child: Text('Tests (${subs.length})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: Gov.navy))),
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
                      const Text('Choose the tests to perform at this establishment.'),
                      if (Session.I.isField) ...[
                        const SizedBox(height: 12),
                        FilledButton.icon(onPressed: _addTests, icon: const Icon(Icons.add), label: const Text('Add tests')),
                      ],
                    ]),
                  ),
                ),
              for (final sub in subs) _TestCard(
                sub: sub,
                open: _openTests.contains(sub['id']),
                onToggle: () => setState(() => _openTests.contains(sub['id']) ? _openTests.remove(sub['id']) : _openTests.add(sub['id'] as String)),
                onOpen: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => SubScreen(subId: sub['id'] as String)));
                  if (mounted) _load();
                },
                onChanged: _load,
              ),
            ]),
          );
        },
      ),
    );
  }
}


/// One test, folded by default: name, code, status, number of collection points.
/// Opened: its collection points (photo, GPS) with "Add collection point", and a button to the test's steps.
class _TestCard extends StatefulWidget {
  final Map sub;
  final bool open;
  final VoidCallback onToggle;
  final Future<void> Function() onOpen;
  final Future<void> Function() onChanged;
  const _TestCard({required this.sub, required this.open, required this.onToggle, required this.onOpen, required this.onChanged});
  @override
  State<_TestCard> createState() => _TestCardState();
}

class _TestCardState extends State<_TestCard> {
  Json? _detail;
  bool _loading = false;

  Future<void> _fetch() async {
    setState(() => _loading = true);
    try {
      final d = await Api.I.getMap('/subs/${widget.sub['id']}');
      if (mounted) setState(() => _detail = d);
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void didUpdateWidget(covariant _TestCard old) {
    super.didUpdateWidget(old);
    if (widget.open && (_detail == null || old.sub != widget.sub)) _fetch();
  }

  @override
  void initState() {
    super.initState();
    if (widget.open) _fetch();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.sub;
    final n = (s['pointCount'] as num?)?.toInt() ?? 0;
    final d = _detail;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          onTap: widget.onToggle,
          child: Container(
            decoration: BoxDecoration(
              color: widget.open ? Gov.navySoft : null,
              border: const Border(left: BorderSide(color: Gov.saffron, width: 4)),
            ),
            padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
            child: Row(children: [
              CircleAvatar(
                backgroundColor: Gov.navySoft,
                child: Text('${s['testShort']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Gov.navy)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${s['testName']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
                  Text('${s['sampleCode']}', style: const TextStyle(color: Gov.muted, fontSize: 12.5)),
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    StatusChip.forSub(s),
                    Pill('$n point${n == 1 ? '' : 's'}', icon: Icons.place_outlined, bg: Gov.navySoft, fg: Gov.navy),
                    if ((s['pendingReprints'] as num? ?? 0) > 0) StatusChip('Reprint pending', Colors.orange.shade800),
                  ]),
                ]),
              ),
              Icon(widget.open ? Icons.expand_less : Icons.expand_more, color: Gov.navy),
            ]),
          ),
        ),
        if (widget.open)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_loading && d == null) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator())),
              if (d != null) ...[
                const Text('Collection points', style: TextStyle(fontWeight: FontWeight.w800, color: Gov.navy)),
                const SizedBox(height: 8),
                CollectionPoints(
                  sub: d,
                  editable: Session.I.isField && (d['officer'] == null || (d['officer'] as Map)['id'] == Session.I.userId),
                  reload: () async {
                    await _fetch();
                    await widget.onChanged();
                  },
                ),
                const SizedBox(height: 10),
              ],
              FilledButton.icon(
                onPressed: widget.onOpen,
                icon: Icon(s['status'] == 'sealed' ? Icons.visibility : Icons.play_arrow),
                label: Text(s['status'] == 'sealed' ? 'View sealed sample' : s['status'] == 'open' ? 'Start this test' : 'Continue this test'),
              ),
            ]),
          ),
      ]),
    );
  }
}
