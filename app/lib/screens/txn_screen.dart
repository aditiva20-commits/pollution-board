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
  final bool addPointFirst; // just created: open "add collection point" straight away
  const TxnScreen({super.key, required this.txnId, this.addPointFirst = false});
  @override
  State<TxnScreen> createState() => _TxnScreenState();
}

class _TxnScreenState extends State<TxnScreen> {
  Json? _t;
  final Set<String> _openPoints = {}; // collection points are folded until tapped
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load().then((_) {
      if (widget.addPointFirst && mounted && _t != null && ((_t!['points'] as List?) ?? const []).isEmpty) _addPoint();
    });
  }

  Future<void> _addPoint() async {
    final t = _t;
    if (t == null) return;
    final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => PointScreen(txn: t)));
    if (ok == true) await _load();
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

  Future<void> _addTest([String? pointId]) async {
    List<Json> types;
    try {
      types = await Api.I.getList('/test-types');
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
      return;
    }
    if (!mounted) return;
    final code = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(title: const Text('Add a test'), children: [
        for (final t in types)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, t['code'] as String),
            child: ListTile(title: Text(t['name'] as String), subtitle: Text(t['description'] as String? ?? '')),
          ),
      ]),
    );
    if (code == null) return;
    try {
      await Api.I.post('/transactions/${widget.txnId}/subs', {'testCode': code, if (pointId != null) 'pointId': pointId});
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
          final points = ((t['points'] as List?) ?? const []).cast<Map>();
          final loose = subs.where((s) => s['pointId'] == null).toList();
          Widget subTile(Map s) => Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  leading: CircleAvatar(
                    backgroundColor: Gov.navySoft,
                    child: Text(s['testShort'] as String, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Gov.navy)),
                  ),
                  title: Text(s['testName'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s['sampleCode'] as String),
                    const SizedBox(height: 4),
                    Wrap(spacing: 6, runSpacing: 4, children: [
                      StatusChip.forSub(s),
                      if ((s['pendingReprints'] as num? ?? 0) > 0) StatusChip('Reprint pending', Colors.orange.shade800),
                      if ((s['approvedReprints'] as num? ?? 0) > 0) StatusChip('Reprint approved', Colors.blue.shade700),
                    ]),
                  ]),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => SubScreen(subId: s['id'] as String)));
                    if (mounted) _load();
                  },
                ),
              );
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
                Expanded(child: Text('Collection points (${points.length})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: Gov.navy))),
              ]),
              const SizedBox(height: 10),
              if (points.isEmpty && loose.isEmpty)
                Card(
                  color: Gov.saffronSoft,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const Text('No collection point yet', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
                      const SizedBox(height: 4),
                      const Text('Add the place where samples are taken – its location and the tests to perform there.'),
                      if (Session.I.isField) ...[
                        const SizedBox(height: 12),
                        FilledButton.icon(onPressed: _addPoint, icon: const Icon(Icons.add_location_alt), label: const Text('Add collection point')),
                      ],
                    ]),
                  ),
                ),
              for (final p in points)
                Builder(builder: (context) {
                  final id = p['id'] as String;
                  final open = _openPoints.contains(id);
                  final ps = subs.where((s) => s['pointId'] == id).toList();
                  final done = ps.where((s) => s['status'] == 'sealed').length;
                  return Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      InkWell(
                        onTap: () => setState(() => open ? _openPoints.remove(id) : _openPoints.add(id)),
                        child: Container(
                          decoration: BoxDecoration(
                            color: open ? Gov.navySoft : null,
                            border: const Border(left: BorderSide(color: Gov.saffron, width: 4)),
                          ),
                          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                          child: Row(children: [
                            CircleAvatar(
                              radius: 17,
                              backgroundColor: Gov.navy,
                              child: Text('${p['seq']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('${p['name']}', maxLines: 2, overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: Gov.navy)),
                                const SizedBox(height: 2),
                                Text('${ps.length} test${ps.length == 1 ? '' : 's'} · $done sealed', style: const TextStyle(color: Gov.muted, fontSize: 13)),
                              ]),
                            ),
                            Icon(open ? Icons.expand_less : Icons.expand_more, color: Gov.navy),
                          ]),
                        ),
                      ),
                      if (open)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            if ((p['description'] ?? '') != '') Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('${p['description']}')),
                            Text('GPS ${(p['gps']['lat'] as num).toStringAsFixed(6)}, ${(p['gps']['lng'] as num).toStringAsFixed(6)}'
                                '${p['gps']['accuracy'] != null ? ' ±${(p['gps']['accuracy'] as num).round()} m' : ''}',
                                style: const TextStyle(color: Gov.muted, fontSize: 12.5)),
                            const SizedBox(height: 10),
                            for (final s in ps) subTile(s),
                            if (Session.I.isField)
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton.icon(onPressed: () => _addTest(id), icon: const Icon(Icons.add), label: const Text('Add test here')),
                              ),
                          ]),
                        ),
                    ]),
                  );
                }),
              if (loose.isNotEmpty)
                SectionCard(
                  title: points.isEmpty ? 'Tests' : 'Tests without a collection point',
                  icon: Icons.science_outlined,
                  child: Column(children: [for (final s in loose) subTile(s)]),
                ),
              if (Session.I.isField && (points.isNotEmpty || loose.isNotEmpty))
                OutlinedButton.icon(onPressed: _addPoint, icon: const Icon(Icons.add_location_alt), label: const Text('Add another collection point')),
            ]),
          );
        },
      ),
    );
  }
}
