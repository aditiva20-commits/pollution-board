import 'package:flutter/material.dart';

import '../api.dart';
import '../util.dart';
import '../widgets/common.dart';
import 'sample_detail.dart';

class ApprovalsScreen extends StatefulWidget {
  const ApprovalsScreen({super.key});
  @override
  State<ApprovalsScreen> createState() => _ApprovalsScreenState();
}

class _ApprovalsScreenState extends State<ApprovalsScreen> {
  List<Json> _all = [];
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _all.isEmpty;
      _error = null;
    });
    try {
      final r = await Api.I.getList('/reprints');
      if (mounted) setState(() => _all = r);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _decide(Json r, bool approve) async {
    final remark = TextEditingController();
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: Text(approve ? 'Approve reprint' : 'Reject reprint'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${r['sampleCode']} · label ${(r['copies'] as List).join(' + ')}\n“${r['reason']}”'),
            const SizedBox(height: 12),
            TextField(controller: remark, decoration: InputDecoration(labelText: approve ? 'Remark (optional)' : 'Reason for rejection', errorText: err)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(
              style: approve ? null : FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error),
              onPressed: () {
                if (!approve && remark.text.trim().length < 3) {
                  setS(() => err = 'Give a reason');
                  return;
                }
                Navigator.pop(c, true);
              },
              child: Text(approve ? 'Approve' : 'Reject'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await Api.I.post('/reprints/${r['id']}/decision', {'approve': approve, 'remark': remark.text.trim()});
      if (mounted) showMsg(context, approve ? 'Approved – the officer can now print once, on camera' : 'Rejected');
      _load();
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = _all.where((r) => r['status'] == 'pending').toList();
    final done = _all.where((r) => r['status'] != 'pending').take(30).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Reprint approvals')),
      body: AsyncBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        builder: () => RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Text('Waiting for decision', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            if (pending.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No pending requests.')),
            for (final r in pending)
              SectionCard(
                title: r['sampleCode'] as String,
                trailing: StatusChip('Label ${(r['copies'] as List).join(' + ')}', Colors.orange.shade800),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('${r['testName']} · ${r['site']}'),
                  const SizedBox(height: 6),
                  Text('“${r['reason']}”', style: const TextStyle(fontStyle: FontStyle.italic)),
                  const SizedBox(height: 4),
                  Text('${(r['requestedBy'] as Map)['name']} · ${fmtDate(r['requestedAt'])} · ${r['labelsIssued']} label(s) issued so far',
                      style: TextStyle(color: Theme.of(context).hintColor)),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SampleScreen(code: r['sampleCode'] as String))),
                        child: const Text('View'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
                        onPressed: () => _decide(r, false),
                        child: const Text('Reject'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: FilledButton(onPressed: () => _decide(r, true), child: const Text('Approve'))),
                  ]),
                ]),
              ),
            const SizedBox(height: 12),
            Text('Recent decisions', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            for (final r in done)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${r['sampleCode']} · reprint #${r['seqNo']}'),
                subtitle: Text('${(r['status'] as String).toUpperCase()} · ${r['decidedBy'] ?? ''} · ${fmtDate(r['decidedAt'])}'),
              ),
          ]),
        ),
      ),
    );
  }
}
