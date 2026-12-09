import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../config.dart';
import '../edition.dart';
import '../theme.dart';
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
  final _listKey = GlobalKey();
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
      final t = await Api.I.getList('/transactions?mode=${Edition.evidenceMode}&q=$q');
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
    const titles = {'Dr.', 'Dr', 'Mr.', 'Mrs.', 'Ms.', 'Shri', 'Smt.', 'Er.'};
    final first = s.name.split(' ').firstWhere((p) => p.isNotEmpty && !titles.contains(p), orElse: () => s.name);
    return Scaffold(
      floatingActionButton: s.isField
          ? FloatingActionButton.extended(onPressed: () => _open(const NewTxnScreen()), icon: const Icon(Icons.add_location_alt), label: const Text('New collection'))
          : null,
      body: AsyncBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        builder: () => RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: EdgeInsets.zero, children: [
            // ── navy header ──
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Gov.navyDark, Gov.navy]),
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(26)),
              ),
              child: SafeArea(
                bottom: false,
                child: Column(children: [
                  const TricolourBar(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 6, 0),
                    child: Row(children: [
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                        child: const ClipOval(child: AppLogo(size: 38)),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(AppConfig.appName, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 17)),
                          Text(Edition.tagline, style: TextStyle(color: Color(0xFFC9D3F2), fontSize: 12)),
                        ]),
                      ),
                      IconButton(tooltip: 'Settings', color: Colors.white, icon: const Icon(Icons.settings_outlined), onPressed: () => _open(const SettingsScreen())),
                      IconButton(
                        tooltip: 'Sign out',
                        color: Colors.white,
                        icon: const Icon(Icons.logout),
                        onPressed: () async {
                          if (await confirm(context, 'Sign out?', 'You will need a one-time code to sign in again.', ok: 'Sign out')) {
                            await Session.I.logout();
                          }
                        },
                      ),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 22),
                    child: Row(children: [
                      CircleAvatar(
                        radius: 26,
                        backgroundColor: Gov.saffron,
                        child: Text(s.name.isNotEmpty ? s.name[0] : '?', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 22)),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Namaste, $first', style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 2),
                          Text('${roleNames[s.role] ?? s.role} · ${u['empCode']} · Region ${u['regionCode']}',
                              style: const TextStyle(color: Color(0xFFC9D3F2), fontSize: 13)),
                        ]),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 96),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                // ── services ──
                Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const Padding(
                        padding: EdgeInsets.only(left: 8, bottom: 4),
                        child: Text('Services', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Gov.navy)),
                      ),
                      GridView.count(
                        crossAxisCount: 3,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        childAspectRatio: 0.98,
                        children: [
                          if (s.isField) ServiceTile(Icons.add_location_alt, 'New collection', color: Gov.saffron, onTap: () => _open(const NewTxnScreen())),
                          ServiceTile(Icons.inventory_2_outlined, 'My collections', onTap: () => Scrollable.ensureVisible(_listKey.currentContext!, duration: const Duration(milliseconds: 400))),
                          if (s.isSupervisor)
                            ServiceTile(Icons.approval_outlined, 'Reprint approvals', color: const Color(0xFF7A3CC2), badge: _pendingApprovals, onTap: () => _open(const ApprovalsScreen())),
                          if (s.isLab) ServiceTile(Icons.qr_code_scanner, 'Receive at lab', color: Gov.green, onTap: () => _open(const LabScreen())),
                          if (s.isField || s.isLab) ServiceTile(Icons.print_outlined, 'Label printer', color: const Color(0xFF0E7C86), onTap: () => _open(const SettingsScreen())),
                          ServiceTile(Icons.cloud_upload_outlined, 'Pending uploads', color: const Color(0xFF1565C0), badge: PendingUploads.I.count,
                              onTap: () async {
                                final err = await PendingUploads.I.flushAll();
                                if (context.mounted) showMsg(context, err ?? 'All evidence uploaded', error: err != null);
                              }),
                          ServiceTile(Icons.verified_user_outlined, 'How evidence is protected', color: Gov.green, onTap: () => showDialog<void>(
                                context: context,
                                builder: (c) => AlertDialog(
                                  title: const Text('How evidence is protected'),
                                  content: Text(Edition.isPhoto ? _photoHelp : _videoHelp),
                                  actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
                                ),
                              )),
                        ],
                      ),
                    ]),
                  ),
                ),
                ListenableBuilder(
                  listenable: PendingUploads.I,
                  builder: (_, __) => PendingUploads.I.count == 0
                      ? const SizedBox.shrink()
                      : Card(
                          color: Gov.saffronSoft,
                          child: ListTile(
                            leading: const Icon(Icons.cloud_upload, color: Gov.saffron),
                            title: Text('${PendingUploads.I.count} evidence item(s) waiting to upload', style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.w700)),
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
                if (s.isSupervisor && _pendingApprovals > 0)
                  _Tile(Icons.approval, 'Label reprint requests', '$_pendingApprovals waiting for your decision', badge: _pendingApprovals, onTap: () => _open(const ApprovalsScreen())),
                const SizedBox(height: 6),
                Row(key: _listKey, children: [
                  Container(width: 4, height: 20, color: Gov.saffron),
                  const SizedBox(width: 8),
                  const Expanded(child: Text('Sample collections', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: Gov.navy))),
                  Text('${_txns.length} shown', style: const TextStyle(color: Gov.muted, fontSize: 12.5)),
                ]),
                const SizedBox(height: 10),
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
                const SizedBox(height: 12),
                if (_txns.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(_q.isEmpty ? 'No collections yet in your region.' : 'No match.', textAlign: TextAlign.center),
                  ),
                for (final t in _txns) _TxnCard(t, onTap: () => _open(TxnScreen(txnId: t['id'] as String))),
                const OfficialFooter(),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

const _videoHelp = 'Each sample is filmed without a break from collection to sealing, inside this app. '
    'Labels print while the video runs, so the camera never stops. Photos and videos are stamped with GPS and time, '
    'fingerprinted (SHA-256) on the phone and checked again by the server. The sealed record and the custody log are hash-locked; '
    'the lab films the packet again on arrival and compares both videos side by side.';
const _photoHelp = 'Each sample follows seven guided photos taken in this app: site, collection, closed container, sealed packet '
    'with its seal number, label H, label V, and the witness with the sealed sample. Every photo is stamped with GPS and time and fingerprinted. '
    'The server only accepts label photos after the label was printed and refuses photos of the open sample after printing, so the order is proven. '
    'The lab photographs the packet and must find the same seal number.';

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
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text('${t['txnNo']}', style: const TextStyle(fontWeight: FontWeight.w800, color: Gov.navy, letterSpacing: 0.3)),
              const SizedBox(width: 8),
              ModeBadge(t['evidenceMode'] as String?),
              const Spacer(),
              Text('$sealed/${subs.length} sealed', style: const TextStyle(fontWeight: FontWeight.w700, color: Gov.green)),
            ]),
            const SizedBox(height: 6),
            Text('${site['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
            const SizedBox(height: 2),
            Text('${site['village']}, ${site['district']} · ${t['purpose']} · ${fmtDate(t['createdAt'])}', style: TextStyle(color: Theme.of(context).hintColor)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final s in subs) Chip(visualDensity: VisualDensity.compact, label: Text('${s['testName']}'), avatar: Icon(Icons.circle, size: 10, color: s['status'] == 'sealed' ? Gov.green : s['status'] == 'in_progress' ? Gov.saffron : Colors.grey)),
            ]),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: subs.isEmpty ? 0 : sealed / subs.length, minHeight: 6, borderRadius: BorderRadius.circular(4), color: Gov.green, backgroundColor: Gov.navySoft),
          ]),
        ),
      ),
    );
  }
}
