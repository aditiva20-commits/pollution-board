import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../config.dart';
import '../services/pending_uploads.dart';
import '../session.dart';
import '../util.dart';
import '../widgets/common.dart';
import 'approvals_screen.dart';
import 'lab_screen.dart';
import 'new_txn_screen.dart';
import 'settings_screen.dart';
import 'txn_screen.dart';

const roleNames = {'officer': 'Field officer', 'supervisor': 'Supervisor', 'lab': 'Lab receiving', 'admin': 'Administrator'};

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<Json> _txns = [];
  int _pendingApprovals = 0;
  bool _loading = true;
  Object? _error;
  String _q = '';
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _load();
    PendingUploads.I.startAutoSync();
    if (PendingUploads.I.count > 0) PendingUploads.I.flushAll();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _txns.isEmpty;
      _error = null;
    });
    try {
      final q = Uri.encodeQueryComponent(_q);
      final t = await Api.I.getList('/transactions?q=$q');
      var pa = 0;
      if (Session.I.isSupervisor) pa = (await Api.I.getList('/reprints?status=pending')).length;
      if (mounted) {
        setState(() {
          _txns = t;
          _pendingApprovals = pa;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = Session.I;
    final u = s.user!;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 8,
        title: const Row(children: [AppLogo(size: 34), SizedBox(width: 10), Text(AppConfig.appName)]),
        actions: [
          IconButton(tooltip: 'Settings', icon: const Icon(Icons.settings), onPressed: () => _open(const SettingsScreen())),
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout),
            onPressed: () async {
              if (await confirm(context, 'Sign out?', 'You will need your credentials to sign in again.', ok: 'Sign out')) {
                await Session.I.logout();
              }
            },
          ),
        ],
      ),
      floatingActionButton: s.isField
          ? FloatingActionButton.extended(onPressed: () => _open(const NewTxnScreen()), icon: const Icon(Icons.add), label: const Text('New collection'))
          : null,
      body: AsyncBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        builder: () => RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
            Card(
              child: ListTile(
                leading: CircleAvatar(child: Text(s.name.isNotEmpty ? s.name[0] : '?')),
                title: Text('Namaste, ${s.name.split(' ').first}', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${roleNames[s.role] ?? s.role} · ${u['empCode']} · ${u['regionCode']}'),
              ),
            ),
            const SizedBox(height: 10),
            ListenableBuilder(
              listenable: PendingUploads.I,
              builder: (_, __) => PendingUploads.I.count == 0
                  ? const SizedBox.shrink()
                  : Card(
                      color: Colors.orange.shade50,
                      child: ListTile(
                        leading: const Icon(Icons.cloud_upload, color: Colors.orange),
                        title: Text('${PendingUploads.I.count} evidence item(s) waiting to upload', style: const TextStyle(color: Colors.black87)),
                        subtitle: Text(
                          PendingUploads.I.currentName != null && PendingUploads.I.progress != null
                              ? 'Uploading ${PendingUploads.I.currentName} – ${(PendingUploads.I.progress! * 100).round()}%'
                              : PendingUploads.I.lastError != null
                                  ? 'Paused: ${PendingUploads.I.lastError}. Retrying automatically.'
                                  : 'Saved on this device. Uploads continue automatically when there is network.',
                          style: const TextStyle(color: Colors.black54),
                        ),
                        trailing: PendingUploads.I.busy
                            ? const CircularProgressIndicator()
                            : TextButton(
                                onPressed: () async {
                                  final err = await PendingUploads.I.flushAll();
                                  if (!context.mounted) return;
                                  showMsg(context, err ?? 'All evidence uploaded', error: err != null);
                                  _load();
                                },
                                child: const Text('Upload now'),
                              ),
                      ),
                    ),
            ),
            if (s.isSupervisor)
              _Tile(Icons.approval, 'Label reprint requests', _pendingApprovals == 0 ? 'Nothing waiting' : '$_pendingApprovals waiting for your decision',
                  badge: _pendingApprovals, onTap: () => _open(const ApprovalsScreen())),
            if (s.isLab)
              _Tile(Icons.qr_code_scanner, 'Receive & verify samples', 'Scan the barcode, check integrity, record receipt', onTap: () => _open(const LabScreen())),
            const SizedBox(height: 8),
            Text('Sample collection transactions', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search number, site, village or sample code', isDense: true),
              onChanged: (v) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 400), () {
                  _q = v.trim();
                  _load();
                });
              },
            ),
            const SizedBox(height: 10),
            if (_txns.isEmpty)
              Padding(
                padding: const EdgeInsets.all(32),
                child: Text(_q.isEmpty ? 'No collections yet in your region.' : 'No match.', textAlign: TextAlign.center),
              ),
            for (final t in _txns) _TxnCard(t, onTap: () => _open(TxnScreen(txnId: t['id'] as String))),
          ]),
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final String title, subtitle;
  final int badge;
  final VoidCallback onTap;
  const _Tile(this.icon, this.title, this.subtitle, {this.badge = 0, required this.onTap});
  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: ListTile(
          leading: Badge(isLabelVisible: badge > 0, label: Text('$badge'), child: Icon(icon, size: 30)),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        ),
      );
}

class _TxnCard extends StatelessWidget {
  final Json t;
  final VoidCallback onTap;
  const _TxnCard(this.t, {required this.onTap});
  @override
  Widget build(BuildContext context) {
    final subs = (t['subs'] as List).cast<Map>();
    final sealed = subs.where((s) => s['status'] == 'sealed').length;
    final site = t['site'] as Map;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('${t['txnNo']} · ${site['name']}', style: const TextStyle(fontWeight: FontWeight.w700))),
              Text('$sealed/${subs.length} sealed'),
            ]),
            const SizedBox(height: 2),
            Text('${site['village']}, ${site['district']} · ${t['purpose']} · ${fmtDate(t['createdAt'])}', style: TextStyle(color: Theme.of(context).hintColor)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final s in subs) Chip(visualDensity: VisualDensity.compact, label: Text('${s['testName']}'), avatar: Icon(Icons.circle, size: 10, color: s['status'] == 'sealed' ? Colors.green : s['status'] == 'in_progress' ? Colors.orange : Colors.grey)),
            ]),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: subs.isEmpty ? 0 : sealed / subs.length, minHeight: 5, borderRadius: BorderRadius.circular(4)),
          ]),
        ),
      ),
    );
  }
}
