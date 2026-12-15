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
import '../widgets/picker_field.dart';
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
  String? _openTxn; // only one collection's tests are folded out at a time
  final _listKey = GlobalKey();
  List<Json> _txns = [];
  int _pendingApprovals = 0;
  bool _loading = true;
  Object? _error;
  String _q = '';
  Timer? _debounce;
  // filters
  String? _district, _testCode;
  DateTimeRange? _dates;
  List<String> _districts = [];
  List<Json> _testTypes = [];
  int get _filterCount => (_district != null ? 1 : 0) + (_testCode != null ? 1 : 0) + (_dates != null ? 1 : 0);
  String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  String _short(DateTime d) => '${d.day.toString().padLeft(2, '0')} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][d.month - 1]}';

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
      final qp = {
        'mode': Edition.evidenceMode,
        'limit': '10', // latest 10 – use search / filters to find older ones
        if (_q.isNotEmpty) 'q': _q,
        if (_district != null) 'district': _district!,
        if (_testCode != null) 'testCode': _testCode!,
        if (_dates != null) 'from': _day(_dates!.start),
        if (_dates != null) 'to': _day(_dates!.end),
      };
      final t = await Api.I.getList('/transactions?${Uri(queryParameters: qp).query}');
      if (_districts.isEmpty) {
        try {
          final f = await Api.I.getMap('/transactions/filters');
          _districts = (f['districts'] as List).cast<String>();
          _testTypes = (f['testTypes'] as List).map((e) => Json.from(e as Map)).toList();
        } catch (_) {}
      }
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

  Future<void> _filters() async {
    var district = _district, test = _testCode;
    var dates = _dates;
    final apply = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(c).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Filter collections', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Gov.navy)),
            const SizedBox(height: 16),
            PickerField<String?>(
              label: 'City / district',
              icon: Icons.location_city,
              value: district,
              options: [const PickOption<String?>(null, 'All cities'), for (final d in _districts) PickOption<String?>(d, d)],
              onChanged: (v) => set(() => district = v),
            ),
            const SizedBox(height: 12),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () async {
                final now = DateTime.now();
                final r = await showDateRangePicker(
                  context: c,
                  firstDate: DateTime(now.year - 3),
                  lastDate: DateTime(now.year, now.month, now.day),
                  initialDateRange: dates,
                  helpText: 'Collections created between',
                );
                if (r != null) set(() => dates = r);
              },
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'Date range',
                  prefixIcon: const Icon(Icons.date_range),
                  suffixIcon: dates == null ? null : IconButton(icon: const Icon(Icons.clear), onPressed: () => set(() => dates = null)),
                ),
                child: Text(dates == null ? 'Any date' : '${_short(dates!.start)} – ${_short(dates!.end)} ${dates!.end.year}'),
              ),
            ),
            const SizedBox(height: 12),
            PickerField<String?>(
              label: 'Sample type',
              icon: Icons.science_outlined,
              value: test,
              options: [
                const PickOption<String?>(null, 'All sample types'),
                for (final t in _testTypes) PickOption<String?>(t['code'] as String, t['name'] as String, badge: t['short'] as String?),
              ],
              onChanged: (v) => set(() => test = v),
            ),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => set(() {
                    district = null;
                    test = null;
                    dates = null;
                  }),
                  child: const Text('Clear all'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(flex: 2, child: FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Show results'))),
            ]),
          ]),
        ),
      ),
    );
    if (apply != true) return;
    setState(() {
      _district = district;
      _testCode = test;
      _dates = dates;
    });
    _load();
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
                    padding: EdgeInsets.fromLTRB(pagePad(context, max: 1000).left, 12, pagePad(context, max: 1000).right - 10, 0),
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
                    padding: EdgeInsets.fromLTRB(pagePad(context, max: 1000).left, 14, pagePad(context, max: 1000).right, 22),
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
              padding: pagePad(context, max: 1000).copyWith(top: 14, bottom: 96),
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
                      GridView(
                        padding: EdgeInsets.zero, // no inherited status-bar padding (was leaving a blank band)
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        // fixed tile size: 3 per row on phones, more on tablets – no stretched empty space
                        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 140, mainAxisExtent: 118),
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
                  Text(_q.isEmpty && _filterCount == 0 ? 'Latest ${_txns.length}' : '${_txns.length} found', style: const TextStyle(color: Gov.muted, fontSize: 12.5)),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search number, site, village or sample code', isDense: true),
                      onChanged: (v) {
                        _debounce?.cancel();
                        _debounce = Timer(const Duration(milliseconds: 400), () {
                          _q = v.trim();
                          _load();
                        });
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Badge(
                    isLabelVisible: _filterCount > 0,
                    label: Text('$_filterCount'),
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                      onPressed: _filters,
                      icon: const Icon(Icons.tune),
                      label: const Text('Filter'),
                    ),
                  ),
                ]),
                if (_filterCount > 0) ...[
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    if (_district != null)
                      InputChip(avatar: const Icon(Icons.location_city, size: 16), label: Text(_district!), onDeleted: () {
                        setState(() => _district = null);
                        _load();
                      }),
                    if (_dates != null)
                      InputChip(avatar: const Icon(Icons.date_range, size: 16), label: Text('${_short(_dates!.start)} – ${_short(_dates!.end)}'), onDeleted: () {
                        setState(() => _dates = null);
                        _load();
                      }),
                    if (_testCode != null)
                      InputChip(
                        avatar: const Icon(Icons.science_outlined, size: 16),
                        label: Text(_testTypes.firstWhere((t) => t['code'] == _testCode, orElse: () => {'name': _testCode})['name'] as String),
                        onDeleted: () {
                          setState(() => _testCode = null);
                          _load();
                        },
                      ),
                  ]),
                ],
                const SizedBox(height: 12),
                if (_txns.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(_q.isEmpty && _filterCount == 0 ? 'No collections yet in your region.' : 'No collection matches the search / filters.', textAlign: TextAlign.center),
                  ),
                LayoutBuilder(builder: (_, c) {
                  // two columns of collection cards on tablets
                  final cols = c.maxWidth >= 720 ? 2 : 1;
                  final w = (c.maxWidth - (cols - 1) * 12) / cols;
                  return Wrap(spacing: 12, children: [
                    for (final t in _txns)
                      SizedBox(
                        width: w,
                        child: _TxnCard(t,
                            open: _openTxn == t['id'],
                            onToggle: () => setState(() => _openTxn = _openTxn == t['id'] ? null : t['id'] as String),
                            onTap: () => _open(TxnScreen(txnId: t['id'] as String))),
                      ),
                  ]);
                }),
                const OfficialFooter(),
              ]),
            ),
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

/// A collection on the home list. Its tests fold out; only one collection is open at a time.
class _TxnCard extends StatelessWidget {
  final Json t;
  final VoidCallback onTap;
  final bool open;
  final VoidCallback onToggle;
  const _TxnCard(this.t, {required this.onTap, required this.open, required this.onToggle});
  @override
  Widget build(BuildContext context) {
    final subs = (t['subs'] as List).cast<Map>();
    final sealed = subs.where((s) => s['status'] == 'sealed').length;
    final points = ((t['points'] as List?) ?? const []).length;
    final site = t['site'] as Map;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text('${t['txnNo']}', style: const TextStyle(fontWeight: FontWeight.w800, color: Gov.navy, letterSpacing: 0.3)),
              const Spacer(),
              Text('$sealed/${subs.length} sealed', style: const TextStyle(fontWeight: FontWeight.w700, color: Gov.green)),
            ]),
            const SizedBox(height: 6),
            Text('${site['name']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
            const SizedBox(height: 2),
            Text('${site['village']}, ${site['district']} · ${fmtDate(t['createdAt'])}', style: const TextStyle(color: Gov.muted)),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: subs.isEmpty ? 0 : sealed / subs.length, minHeight: 6, borderRadius: BorderRadius.circular(4), color: Gov.green, backgroundColor: Gov.navySoft),
            // tests stay folded away until asked for
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: subs.isEmpty ? null : onToggle,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(children: [
                  const Icon(Icons.science_outlined, size: 18, color: Gov.navy),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      subs.isEmpty ? 'No tests yet – open to add a collection point' : '${subs.length} test${subs.length == 1 ? '' : 's'}${points > 0 ? ' · $points point${points == 1 ? '' : 's'}' : ''}',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: Gov.navy, fontSize: 13.5),
                    ),
                  ),
                  if (subs.isNotEmpty) Icon(open ? Icons.expand_less : Icons.expand_more, color: Gov.navy),
                ]),
              ),
            ),
            if (open)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final s in subs)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text('${s['testName']}'),
                      avatar: Icon(Icons.circle, size: 10, color: s['status'] == 'sealed' ? Gov.green : s['status'] == 'in_progress' ? Gov.saffron : Colors.grey),
                    ),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}
