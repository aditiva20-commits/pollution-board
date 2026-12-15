import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../api.dart';
import '../config.dart';
import '../demo.dart';
import '../edition.dart';
import '../services/location_service.dart';
import '../services/osm_direct.dart';
import '../util.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'txn_screen.dart';

const _other = '__other__';

class _Fix {
  final double lat, lng, acc;
  final DateTime at;
  final bool mocked;
  _Fix(this.lat, this.lng, this.acc, this.at, this.mocked);
  factory _Fix.of(Position p) => _Fix(p.latitude, p.longitude, p.accuracy, p.timestamp, p.isMocked);
}

/// New sample collection: live GPS of the site → nearby establishments (OpenStreetMap) or "Other" typed in →
/// owner / address details → tests to perform.
class NewTxnScreen extends StatefulWidget {
  const NewTxnScreen({super.key});
  @override
  State<NewTxnScreen> createState() => _NewTxnScreenState();
}

class _NewTxnScreenState extends State<NewTxnScreen> {
  final _form = GlobalKey<FormState>();
  final _c = {for (final k in ['siteName', 'ownerName', 'ownerMobile', 'village', 'district', 'address']) k: TextEditingController()};
  List<Json> _types = [];
  List<String> _purposes = [];
  String? _purpose;
  final Set<String> _selected = {};
  bool _loading = true, _busy = false;
  Object? _error;
  int _page = 0; // 0 location & establishment · 1 site details · 2 purpose · 3 tests to perform

  // live location
  StreamSubscription<Position>? _gpsSub;
  _Fix? _fix;
  String? _gpsError;
  // nearby establishments
  List<Json> _places = [];
  String? _placeChoice; // place ref, or _other
  bool _placesLoading = false;
  String? _placesError;
  _Fix? _lookedUpAt;
  int _radius = 800;
  String _attribution = '© OpenStreetMap contributors';

  @override
  void initState() {
    super.initState();
    _load();
    _startGps();
  }

  @override
  void dispose() {
    _gpsSub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final t = await Api.I.getList('/test-types');
      final p = (await Api.I.get('/purposes') as List).cast<String>();
      setState(() {
        _types = t;
        _purposes = p;
        _purpose ??= p.first;
      });
    } catch (e) {
      setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ───────── live GPS ─────────
  Future<void> _startGps() async {
    await _gpsSub?.cancel();
    setState(() => _gpsError = null);
    try {
      final first = await LocationService.current(timeout: const Duration(seconds: 25)); // also asks for permission
      _onFix(_Fix(first.lat, first.lng, first.accuracy, first.at, first.mocked));
      if (Demo.on) return;
      _gpsSub = Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, distanceFilter: 3))
          .listen((p) => _onFix(_Fix.of(p)), onError: (Object e) => setState(() => _gpsError = e.toString()));
    } catch (e) {
      if (mounted) setState(() => _gpsError = e.toString());
    }
  }

  void _onFix(_Fix p) {
    if (!mounted) return;
    setState(() => _fix = p);
    final good = p.acc <= AppConfig.gpsMaxAccuracyM;
    final moved = _lookedUpAt == null || Geolocator.distanceBetween(_lookedUpAt!.lat, _lookedUpAt!.lng, p.lat, p.lng) > 150;
    if (good && moved && !_placesLoading) _lookup(p);
  }

  Future<void> _lookup(_Fix p, {int? radius}) async {
    _lookedUpAt = p;
    if (radius != null) _radius = radius;
    setState(() {
      _placesLoading = true;
      _placesError = null;
    });
    try {
      Json r;
      try {
        r = await Api.I.getMap('/places/nearby?lat=${p.lat}&lng=${p.lng}&radius=$_radius');
      } on ApiException catch (e) {
        if (e.isNetwork) rethrow;
        // the server could not reach the map service – ask OpenStreetMap from the phone
        r = {'places': await OsmDirect.nearby(p.lat, p.lng, _radius), 'attribution': '© OpenStreetMap contributors'};
      }
      final list = (r['places'] as List).map((e) => Json.from(e as Map)).toList();
      setState(() {
        _places = list;
        _attribution = r['attribution'] as String? ?? _attribution;
        if (_placeChoice != null && _placeChoice != _other && !list.any((x) => x['ref'] == _placeChoice)) _placeChoice = null;
      });
    } catch (e) {
      setState(() => _placesError = e.toString());
    } finally {
      if (mounted) setState(() => _placesLoading = false);
    }
    // Pre-fill village / district from the GPS point (only empty fields; the officer can edit)
    if (_c['village']!.text.isEmpty || _c['district']!.text.isEmpty) {
      try {
        final a = await Api.I.getMap('/places/reverse?lat=${p.lat}&lng=${p.lng}');
        if (!mounted) return;
        setState(() {
          if (_c['village']!.text.isEmpty && a['village'] != null) _c['village']!.text = a['village'] as String;
          if (_c['district']!.text.isEmpty && a['district'] != null) _c['district']!.text = a['district'] as String;
          if (_c['address']!.text.isEmpty && a['address'] != null) _c['address']!.text = a['address'] as String;
        });
      } catch (_) {}
    }
  }

  Json? get _chosenPlace => _placeChoice == null || _placeChoice == _other ? null : _places.where((x) => x['ref'] == _placeChoice).firstOrNull;

  void _choose(String? v) {
    setState(() {
      _placeChoice = v;
      final p = _chosenPlace;
      if (p != null) {
        _c['siteName']!.text = p['name'] as String;
        if (p['address'] != null && _c['address']!.text.isEmpty) _c['address']!.text = p['address'] as String;
      } else if (v == _other) {
        _c['siteName']!.text = '';
      }
    });
  }

  Future<void> _save() async {
    final fix = _fix;
    if (fix == null) {
      showMsg(context, 'Waiting for the live GPS location of the site', error: true);
      return;
    }
    if (fix.acc > AppConfig.gpsMaxAccuracyM) {
      showMsg(context, 'GPS accuracy is ±${fix.acc.round()} m. Move to open sky and wait for ±${AppConfig.gpsMaxAccuracyM.round()} m or better.', error: true);
      return;
    }
    if (_placeChoice == null) {
      showMsg(context, 'Choose the establishment, or "Other" to type it', error: true);
      return;
    }
    if (_form.currentState?.validate() == false) return;
    final p = _chosenPlace;
    setState(() => _busy = true);
    try {
      final t = Json.from(await Api.I.post('/transactions', {
        for (final e in _c.entries) e.key: e.value.text.trim(),
        'purpose': _purpose,
        'evidenceMode': Edition.evidenceMode,
        'tests': _selected.toList(),
        'pointsPerTest': true, // each test gets its own collection points
        'siteGps': {'lat': fix.lat, 'lng': fix.lng, 'accuracy': fix.acc, 'mocked': fix.mocked},
        'place': p == null
            ? {'source': 'manual'}
            : {'source': 'osm', 'ref': p['ref'], 'category': p['category'], 'distanceM': p['distanceM']},
      }) as Map);
      if (!mounted) return;
      // straight on to the first collection point
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => TxnScreen(txnId: t['id'] as String)));
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(String key, String label, {bool required = false, TextInputType? type, int? maxLength, int maxLines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
          controller: _c[key],
          keyboardType: type,
          maxLength: maxLength,
          maxLines: maxLines,
          decoration: InputDecoration(labelText: required ? '$label *' : label, counterText: ''),
          validator: required ? (v) => (v ?? '').trim().isEmpty ? '$label is required' : null : null,
        ),
      );

  Widget _locationCard() {
    final f = _fix;
    final good = f != null && f.acc <= AppConfig.gpsMaxAccuracyM;
    return SectionCard(
      title: 'Site location',
      trailing: f == null
          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
          : Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.circle, size: 10, color: good ? Colors.green : Colors.orange),
              const SizedBox(width: 4),
              Text('LIVE', style: TextStyle(fontWeight: FontWeight.w800, color: good ? Colors.green.shade700 : Colors.orange.shade800)),
            ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (f == null && _gpsError == null) const Text('Reading GPS… stand at the site entrance or sampling area.'),
        if (_gpsError != null) ...[
          FlagBox(_gpsError!),
          OutlinedButton.icon(onPressed: _startGps, icon: const Icon(Icons.my_location), label: const Text('Try again')),
        ],
        if (f != null) ...[
          KV('Coordinates', '${f.lat.toStringAsFixed(6)}, ${f.lng.toStringAsFixed(6)}'),
          KV('Accuracy', '±${f.acc.round()} m${good ? '' : ' – waiting for ±${AppConfig.gpsMaxAccuracyM.round()} m or better'}'),
          KV('Updated', fmtClock(f.at.toLocal())),
          if (f.mocked) const FlagBox('This phone reports a mock (simulated) location. It will be flagged.'),
        ],
      ]),
    );
  }

  static IconData _placeIcon(String c) {
    final x = c.toLowerCase();
    if (x.contains('factory') || x.contains('manufactur') || x.contains('industr') || x.contains('works')) return Icons.factory_outlined;
    if (x.contains('water') || x.contains('treatment')) return Icons.water_drop_outlined;
    if (x.contains('apartment') || x.contains('housing') || x.contains('residen')) return Icons.apartment_outlined;
    if (x.contains('hospital') || x.contains('clinic') || x.contains('therap') || x.contains('pharm')) return Icons.local_hospital_outlined;
    if (x.contains('hotel') || x.contains('guest') || x.contains('restaurant') || x.contains('food')) return Icons.restaurant_outlined;
    if (x.contains('store') || x.contains('shop') || x.contains('market') || x.contains('salon')) return Icons.storefront_outlined;
    if (x.contains('fuel') || x.contains('gas')) return Icons.local_gas_station_outlined;
    if (x.contains('school') || x.contains('college') || x.contains('university')) return Icons.school_outlined;
    return Icons.place_outlined;
  }

  /// Establishments as a searchable list in a bottom sheet (name, type, distance) instead of a long dropdown.
  Future<void> _pickPlace() async {
    var q = '';
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 720),
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        builder: (c, scroll) => StatefulBuilder(
          builder: (c, set) {
            final list = _places.where((p) => q.isEmpty || '${p['name']} ${p['category']}'.toLowerCase().contains(q.toLowerCase())).toList();
            return Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Row(children: [
                  const Expanded(child: Text('Choose the establishment', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Gov.navy))),
                  Text('${_places.length} nearby', style: const TextStyle(color: Gov.muted)),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: TextField(
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search name or type', isDense: true),
                  onChanged: (v) => set(() => q = v.trim()),
                ),
              ),
              Expanded(
                child: ListView.separated(
                  controller: scroll,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  itemCount: list.length + 1,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (_, i) {
                    if (i == list.length) {
                      return Card(
                        margin: EdgeInsets.zero,
                        color: Gov.saffronSoft,
                        child: ListTile(
                          leading: const CircleAvatar(backgroundColor: Gov.saffron, foregroundColor: Colors.white, child: Icon(Icons.edit)),
                          title: const Text('Other – not in this list', style: TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: const Text('Type the establishment name yourself'),
                          onTap: () => Navigator.pop(c, _other),
                        ),
                      );
                    }
                    final p = list[i];
                    final sel = p['ref'] == _placeChoice;
                    return Card(
                      margin: EdgeInsets.zero,
                      color: sel ? Gov.greenSoft : null,
                      child: ListTile(
                        leading: CircleAvatar(backgroundColor: Gov.navySoft, foregroundColor: Gov.navy, child: Icon(_placeIcon('${p['category']}'))),
                        title: Text('${p['name']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('${p['category']}${(p['address'] ?? '') != '' ? ' · ${p['address']}' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(color: Gov.navySoft, borderRadius: BorderRadius.circular(20)),
                          child: Text('${p['distanceM']} m', style: const TextStyle(fontWeight: FontWeight.w700, color: Gov.navy, fontSize: 12.5)),
                        ),
                        onTap: () => Navigator.pop(c, p['ref'] as String),
                      ),
                    );
                  },
                ),
              ),
            ]);
          },
        ),
      ),
    );
    if (picked != null) _choose(picked);
  }

  Widget _establishmentCard() {
    final f = _fix;
    final waiting = f == null || f.acc > AppConfig.gpsMaxAccuracyM;
    return SectionCard(
      title: 'Establishment',
      trailing: _placesLoading
          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
          : IconButton(
              tooltip: 'Refresh nearby places',
              icon: const Icon(Icons.refresh),
              onPressed: f == null || waiting ? null : () => _lookup(f),
            ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          key: const ValueKey('establishment-picker'),
          borderRadius: BorderRadius.circular(12),
          onTap: waiting && _places.isEmpty ? null : _pickPlace,
          child: InputDecorator(
            isEmpty: _placeChoice == null,
            decoration: InputDecoration(
              labelText: 'Establishment near this location *',
              hintText: waiting ? 'Waiting for GPS…' : 'Tap to choose',
              prefixIcon: const Icon(Icons.apartment_outlined),
              suffixIcon: const Icon(Icons.expand_more),
              helperText: waiting
                  ? 'Nearby places load once the GPS fix is good'
                  : _places.isEmpty && !_placesLoading
                      ? 'No named places found within ${_radius >= 1000 ? '${_radius ~/ 1000} km' : '$_radius m'} – choose Other'
                      : '${_places.length} places within ${_radius >= 1000 ? '${_radius ~/ 1000} km' : '$_radius m'}, nearest first',
            ),
            child: _placeChoice == null
                ? null
                : Text(_placeChoice == _other ? 'Other – typed below' : '${_chosenPlace?['name'] ?? ''}',
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ),
        if (_placesError != null) Padding(padding: const EdgeInsets.only(top: 8), child: FlagBox(_placesError!)),
        if (!waiting && _radius < 2000)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(onPressed: _placesLoading ? null : () => _lookup(f!, radius: 2000), child: const Text('Search a wider area (2 km)')),
          ),
        if (_placeChoice == _other) ...[
          const SizedBox(height: 8),
          TextFormField(
            controller: _c['siteName'],
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Establishment name *', hintText: 'e.g. Shree Ram Dyeing Unit, Kukrail drain outfall'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Type the establishment name' : null,
          ),
        ] else if (_chosenPlace != null) ...[
          const SizedBox(height: 8),
          KV('Selected', '${_chosenPlace!['name']}'),
          KV('Type', '${_chosenPlace!['category']} · ${_chosenPlace!['distanceM']} m from you'),
        ],
        const SizedBox(height: 6),
        Text('Places $_attribution', style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor)),
      ]),
    );
  }

  bool _pageOk({bool tell = false}) {
    void say(String m) {
      if (tell) showMsg(context, m, error: true);
    }

    if (_page == 0) {
      final fix = _fix;
      if (fix == null) {
        say('Waiting for the live GPS location of the site');
        return false;
      }
      if (fix.acc > AppConfig.gpsMaxAccuracyM) {
        say('GPS accuracy is ±${fix.acc.round()} m. Move to open sky and wait for ±${AppConfig.gpsMaxAccuracyM.round()} m or better.');
        return false;
      }
      if (_placeChoice == null) {
        say('Choose the establishment, or "Other" to type it');
        return false;
      }
    }
    if (_page == 3 && _selected.isEmpty) {
      say('Choose at least one test to perform');
      return false;
    }
    if (_form.currentState?.validate() == false) return false;
    return true;
  }

  static const _titles = ['Location & establishment', 'Site details', 'Purpose of the visit', 'Tests to perform'];

  Widget _pageBody() => switch (_page) {
        0 => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_locationCard(), _establishmentCard()]),
        1 => SectionCard(
            title: 'Site details',
            icon: Icons.apartment_outlined,
            child: Column(children: [
              _field('ownerName', 'Owner / occupier / contact person'),
              _field('ownerMobile', 'Contact mobile', type: TextInputType.phone, maxLength: 10),
              _field('village', 'Village / locality', required: true),
              _field('district', 'District / city', required: true),
              _field('address', 'Address / landmark', maxLines: 2),
            ]),
          ),
        2 => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SectionCard(
              title: 'Purpose of the visit',
              icon: Icons.flag_outlined,
              child: DropdownButtonFormField<String>(
                value: _purpose,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Purpose'),
                items: [for (final p in _purposes) DropdownMenuItem(value: p, child: Text(p))],
                onChanged: (v) => setState(() => _purpose = v),
              ),
            ),
            SectionCard(
              title: 'Check before creating',
              icon: Icons.fact_check_outlined,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                KV('Establishment', _chosenPlace?['name'] as String? ?? _c['siteName']!.text.trim()),
                KV('Location', _fix == null ? '—' : '${_fix!.lat.toStringAsFixed(6)}, ${_fix!.lng.toStringAsFixed(6)} ±${_fix!.acc.round()} m'),
                KV('Contact', [_c['ownerName']!.text.trim(), _c['ownerMobile']!.text.trim()].where((x) => x.isNotEmpty).join(' · ')),
                KV('Place', [_c['village']!.text.trim(), _c['district']!.text.trim()].where((x) => x.isNotEmpty).join(', ')),
                KV('Evidence', Edition.isPhoto ? 'Photo process (no video)' : 'Video process'),
                const SizedBox(height: 8),
                const Text('Next: choose the tests to perform. Each test then gets its own collection points (location + photo).', style: TextStyle(color: Gov.muted)),
              ]),
            ),
          ]),
        _ => SectionCard(
            title: 'Tests to perform',
            icon: Icons.science_outlined,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Tick every test to be performed at this establishment. Each test then gets its own collection points.', style: TextStyle(color: Gov.muted)),
              const SizedBox(height: 10),
              LayoutBuilder(builder: (_, c) {
                final cols = c.maxWidth > 640 ? 2 : 1;
                final w = (c.maxWidth - (cols - 1) * 10) / cols;
                return Wrap(spacing: 10, runSpacing: 8, children: [
                  for (final t in _types)
                    SizedBox(
                      width: w,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => setState(() => _selected.contains(t['code']) ? _selected.remove(t['code']) : _selected.add(t['code'] as String)),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: _selected.contains(t['code']) ? Gov.greenSoft : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: _selected.contains(t['code']) ? Gov.green : Gov.line),
                          ),
                          child: Row(children: [
                            Icon(_selected.contains(t['code']) ? Icons.check_box : Icons.check_box_outline_blank,
                                color: _selected.contains(t['code']) ? Gov.green : Gov.muted),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(t['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                                Text(t['description'] as String? ?? '', maxLines: 2, overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Gov.muted, fontSize: 12.5)),
                              ]),
                            ),
                          ]),
                        ),
                      ),
                    ),
                ]);
              }),
            ]),
          ),
      };

  @override
  Widget build(BuildContext context) {
    final last = _page == _titles.length - 1;
    return Scaffold(
      appBar: PbBar(title: const Text('New collection')),
      body: AsyncBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        builder: () => Form(
          key: _form,
          child: Column(children: [
            WizardHeader(step: _page, titles: _titles),
            Expanded(child: ListView(padding: pagePad(context), children: [_pageBody()])),
            WizardButtons(
              onBack: _page == 0 ? null : () => setState(() => _page--),
              onNext: _busy
                  ? null
                  : () {
                      if (!_pageOk(tell: true)) return;
                      if (last) {
                        _save();
                      } else {
                        setState(() => _page++);
                      }
                    },
              nextLabel: last ? (_busy ? 'Creating…' : 'Create (${_selected.length} test${_selected.length == 1 ? '' : 's'})') : 'Next',
            ),
          ]),
        ),
      ),
    );
  }
}
