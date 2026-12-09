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
    if (!_form.currentState!.validate()) return;
    if (_selected.isEmpty) {
      showMsg(context, 'Choose at least one test', error: true);
      return;
    }
    final p = _chosenPlace;
    setState(() => _busy = true);
    try {
      final t = Json.from(await Api.I.post('/transactions', {
        for (final e in _c.entries) e.key: e.value.text.trim(),
        'purpose': _purpose,
        'evidenceMode': Edition.evidenceMode,
        'tests': _selected.toList(),
        'siteGps': {'lat': fix.lat, 'lng': fix.lng, 'accuracy': fix.acc, 'mocked': fix.mocked},
        'place': p == null
            ? {'source': 'manual'}
            : {'source': 'osm', 'ref': p['ref'], 'category': p['category'], 'distanceM': p['distanceM']},
      }) as Map);
      if (!mounted) return;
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
        DropdownButtonFormField<String>(
          value: _placeChoice,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Establishment near this location *',
            helperText: waiting
                ? 'Nearby places load once the GPS fix is good'
                : _places.isEmpty && !_placesLoading
                    ? 'No named places found within ${_radius >= 1000 ? '${_radius ~/ 1000} km' : '$_radius m'} – choose Other'
                    : '${_places.length} places within ${_radius >= 1000 ? '${_radius ~/ 1000} km' : '$_radius m'}, nearest first',
          ),
          items: [
            for (final p in _places)
              DropdownMenuItem(
                value: p['ref'] as String,
                child: Text('${p['name']} · ${p['category']} · ${p['distanceM']} m', overflow: TextOverflow.ellipsis),
              ),
            const DropdownMenuItem(value: _other, child: Text('Other – type the establishment', style: TextStyle(fontWeight: FontWeight.w700))),
          ],
          onChanged: _choose,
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PbBar(title: const Text('New sample collection')),
      body: AsyncBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        builder: () => Form(
          key: _form,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Card(
              color: Edition.isPhoto ? const Color(0xFFE7F0FF) : const Color(0xFFFFF1E8),
              child: ListTile(
                leading: Icon(Edition.isPhoto ? Icons.photo_camera : Icons.videocam, color: Edition.isPhoto ? const Color(0xFF13286B) : const Color(0xFFF26A1B)),
                title: Text(Edition.isPhoto ? 'Photo evidence process' : 'Video evidence process', style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(Edition.isPhoto
                    ? 'Seven guided, GPS-stamped photos, a numbered seal and a witness – no video.'
                    : 'Photos, then one continuous in-app video from collection to sealing with labels.'),
              ),
            ),
            _locationCard(),
            _establishmentCard(),
            SectionCard(
              title: 'Site details',
              child: Column(children: [
                _field('ownerName', 'Owner / occupier / contact person'),
                _field('ownerMobile', 'Contact mobile', type: TextInputType.phone, maxLength: 10),
                _field('village', 'Village / locality', required: true),
                _field('district', 'District', required: true),
                _field('address', 'Address / landmark', maxLines: 2),
                DropdownButtonFormField<String>(
                  value: _purpose,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Purpose'),
                  items: [for (final p in _purposes) DropdownMenuItem(value: p, child: Text(p))],
                  onChanged: (v) => setState(() => _purpose = v),
                ),
              ]),
            ),
            SectionCard(
              title: 'Tests to perform (sub-transactions)',
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final t in _types)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _selected.contains(t['code']),
                    onChanged: (v) => setState(() => v == true ? _selected.add(t['code'] as String) : _selected.remove(t['code'])),
                    title: Text(t['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(t['description'] as String? ?? ''),
                  ),
                const SizedBox(height: 6),
                Text('Any officer of your region can perform any of these tests. You can add more later.', style: TextStyle(color: Theme.of(context).hintColor)),
              ]),
            ),
            FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Creating…' : 'Create transaction')),
          ]),
        ),
      ),
    );
  }
}
