import 'package:flutter/material.dart';

import '../api.dart';
import '../session.dart';
import '../util.dart';
import '../widgets/common.dart';
import 'sub_screen.dart';

class TxnScreen extends StatefulWidget {
  final String txnId;
  const TxnScreen({super.key, required this.txnId});
  @override
  State<TxnScreen> createState() => _TxnScreenState();
}

class _TxnScreenState extends State<TxnScreen> {
  Json? _t;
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

  Future<void> _addTest() async {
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
      await Api.I.post('/transactions/${widget.txnId}/subs', {'testCode': code});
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
          if (belongsToOtherApp(t)) return ListView(padding: const EdgeInsets.all(16), children: [WrongAppCard(t)]);
          final site = t['site'] as Map;
          final subs = (t['subs'] as List).cast<Map>();
          return RefreshIndicator(
            onRefresh: _load,
            child: ListView(padding: const EdgeInsets.all(16), children: [
              SectionCard(
                title: site['name'] as String,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  KV('Transaction', t['txnNo'] as String),
                  KV('Purpose', t['purpose'] as String),
                  KV('Owner / contact', [site['owner'], site['ownerMobile']].where((x) => x != null && x != '').join(' · ')),
                  KV('Location', '${site['village']}, ${site['district']}${(site['address'] ?? '') != '' ? '\n${site['address']}' : ''}'),
                  KV('Created', '${t['createdBy']} · ${fmtDate(t['createdAt'])}'),
                ]),
              ),
              Row(children: [
                Expanded(child: Text('Tests (sub-transactions)', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                if (Session.I.isField) TextButton.icon(onPressed: _addTest, icon: const Icon(Icons.add), label: const Text('Add test')),
              ]),
              const SizedBox(height: 6),
              for (final s in subs)
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    leading: CircleAvatar(child: Text(s['testShort'] as String, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13))),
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
                ),
            ]),
          );
        },
      ),
    );
  }
}
