// Sample data for the screen catalogue (a fake server). Realistic but invented.
import 'package:pollution_board/edition.dart';

typedef J = Map<String, dynamic>;

final mode = Edition.evidenceMode;
final photo = Edition.isPhoto;
String at(int minutes) => DateTime.utc(2026, 12, 9, 4, 30).add(Duration(minutes: minutes)).toIso8601String();

final officer = <String, dynamic>{'id': 1, 'name': 'Ravi Kumar', 'role': 'officer', 'empCode': 'PB-OFF-101', 'regionCode': 'LKO', 'mobile': '9876500001'};
final supervisor = <String, dynamic>{'id': 3, 'name': 'Anil Verma', 'role': 'supervisor', 'empCode': 'PB-SUP-201', 'regionCode': 'LKO', 'mobile': '9876500009'};
final lab = <String, dynamic>{'id': 4, 'name': 'Dr. Meena Rao', 'role': 'lab', 'empCode': 'PB-LAB-301', 'regionCode': 'LKO', 'mobile': '9876500010'};

final regions = [
  {'code': 'LKO', 'name': 'Regional Office – Lucknow'},
  {'code': 'KNP', 'name': 'Regional Office – Kanpur'},
  {'code': 'VNS', 'name': 'Regional Office – Varanasi'},
  {'code': 'AGR', 'name': 'Regional Office – Agra'},
];
const purposes = ['Routine survey', 'Complaint', 'Consent / compliance monitoring', 'Enforcement', 'Research', 'Court directed'];

const containers = ['PET 1 L', 'Glass 1 L (amber)', 'Sterile bottle 250 ml (microbiology)', 'BOD bottle 300 ml'];
const preserv = ['None (ice box 4 °C)', 'HNO3 to pH<2 (metals)', 'H2SO4 to pH<2 (COD/NH3-N)'];
final effluentFields = [
  {'key': 'industry', 'label': 'Industry name', 'type': 'text', 'required': true},
  {'key': 'consentNo', 'label': 'Consent (CTO) number', 'type': 'text', 'required': true},
  {'key': 'point', 'label': 'Sampling point', 'type': 'select', 'options': ['ETP inlet', 'ETP outlet', 'Final discharge', 'Bypass / drain'], 'required': true},
  {'key': 'sampleType', 'label': 'Sample type', 'type': 'select', 'options': ['Grab', 'Composite'], 'required': true},
  {'key': 'container', 'label': 'Container', 'type': 'select', 'options': containers, 'required': true},
  {'key': 'preservative', 'label': 'Preservative', 'type': 'select', 'options': preserv, 'required': true},
  {'key': 'tempC', 'label': 'Temperature (°C)', 'type': 'number', 'required': true},
  {'key': 'fieldPh', 'label': 'Field pH', 'type': 'number', 'required': false},
];
final testTypes = [
  {'code': 'EFFLUENT', 'short': 'EF', 'name': 'Industrial effluent', 'description': 'Consent compliance – pH, TSS, BOD, COD, oil & grease, metals', 'fields': effluentFields},
  {'code': 'GROUND_WATER', 'short': 'GW', 'name': 'Groundwater', 'description': 'Borewell or hand pump – TDS, hardness, fluoride, nitrate, metals', 'fields': []},
  {'code': 'SOIL', 'short': 'SL', 'name': 'Soil', 'description': 'Contamination survey – heavy metals, pH, pesticides, hydrocarbons', 'fields': []},
  {'code': 'SURFACE_WATER', 'short': 'SW', 'name': 'Surface water', 'description': 'River, lake or drain – pH, DO, BOD, COD, coliforms, metals', 'fields': []},
  {'code': 'STACK', 'short': 'ST', 'name': 'Stack emission', 'description': 'Particulate matter, SO2, NOx from chimney', 'fields': []},
];

final site = {
  'name': 'Kanha Dyes & Chemicals Pvt. Ltd.', 'owner': 'Mohan Lal (Plant manager)', 'ownerMobile': '9876511111', 'village': 'Amausi Industrial Area',
  'district': 'Lucknow', 'address': 'Plot 14, Sector B, Amausi Industrial Area', 'purpose': 'Consent / compliance monitoring',
  'gps': {'lat': 26.771153, 'lng': 80.880214, 'accuracy': 4.8}, 'place': {'source': 'osm', 'category': 'Factory'}, 'placeSource': 'osm', 'category': 'Factory',
  'createdAt': '2026-12-09T04:30:00.000Z',
};

J subRow(String id, String code, String test, String short, String status, {String? officerName, int pending = 0, bool received = false, String? point, String? at, String? desc}) =>
    {'pointId': point, 'pointCount': at == null ? 0 : 1,
      if (at != null) 'firstPoint': {'id': 'cp$id', 'name': at, 'description': desc, 'photoId': 'pm$id', 'gps': {'lat': 26.771198, 'lng': 80.880171, 'accuracy': 4.2}}, 'id': id, 'testCode': test, 'testName': testTypes.firstWhere((t) => t['code'] == test)['name'], 'testShort': short, 'sampleCode': code, 'status': status,
      'officer': officerName, 'pendingReprints': pending, 'approvedReprints': 0, 'received': received};

final txn = <String, dynamic>{
  'id': 't1', 'txnNo': 'LKO2612-0042', 'regionCode': 'LKO', 'purpose': 'Consent / compliance monitoring', 'site': site, 'evidenceMode': mode,
  'createdBy': 'Ravi Kumar', 'createdAt': at(0),
  'subs': [
    subRow('s1', 'LKO2612-0042-EF1', 'EFFLUENT', 'EF', 'in_progress', officerName: 'Ravi Kumar', at: 'Final discharge drain', desc: 'Outfall behind the ETP'),
    subRow('s4', 'LKO2612-0042-EF2', 'EFFLUENT', 'EF', 'sealed', officerName: 'Ravi Kumar', at: 'ETP inlet sump'),
    subRow('s3', 'LKO2612-0042-SL1', 'SOIL', 'SL', 'open'),
    subRow('s2', 'LKO2612-0042-GW1', 'GROUND_WATER', 'GW', 'sealed', officerName: 'Priya Sharma', at: 'Borewell near gate 2'),
  ],
  'points': [
    {'id': 'p1', 'seq': 1, 'name': 'Final discharge drain', 'description': 'Outfall behind the ETP, before the open nala', 'gps': {'lat': 26.771198, 'lng': 80.880171, 'accuracy': 4.2, 'mocked': false}},
    {'id': 'p2', 'seq': 2, 'name': 'Borewell near gate 2', 'description': null, 'gps': {'lat': 26.771512, 'lng': 80.879644, 'accuracy': 5.1, 'mocked': false}},
  ],
};
final txns = [
  txn,
  {
    'id': 't2', 'txnNo': 'LKO2612-0041', 'regionCode': 'LKO', 'purpose': 'Complaint', 'evidenceMode': mode, 'createdBy': 'Priya Sharma', 'createdAt': at(-1500),
    'site': {'name': 'Gomti outfall near Daliganj', 'village': 'Daliganj', 'district': 'Lucknow'},
    'subs': [subRow('x1', 'LKO2612-0041-SW1', 'SURFACE_WATER', 'SW', 'sealed', received: true), subRow('x2', 'LKO2612-0041-SL1', 'SOIL', 'SL', 'sealed', received: true)],
  },
  {
    'id': 't3', 'txnNo': 'LKO2612-0039', 'regionCode': 'LKO', 'purpose': 'Routine survey', 'evidenceMode': mode, 'createdBy': 'Ravi Kumar', 'createdAt': at(-4300),
    'site': {'name': 'Sarojini Nagar STP outlet', 'village': 'Sarojini Nagar', 'district': 'Lucknow'},
    'subs': [subRow('y1', 'LKO2612-0039-SE1', 'EFFLUENT', 'EF', 'sealed', pending: 1)],
  },
];

final places = {
  'attribution': '© OpenStreetMap contributors',
  'places': [
    {'ref': 'way/1', 'name': 'Kanha Dyes & Chemicals Pvt. Ltd.', 'category': 'Factory', 'distanceM': 38, 'address': 'Plot 14, Sector B'},
    {'ref': 'way/2', 'name': 'Amausi Common Effluent Treatment Plant', 'category': 'Wastewater plant', 'distanceM': 210},
    {'ref': 'way/3', 'name': 'Shree Ram Textiles', 'category': 'Factory', 'distanceM': 265},
    {'ref': 'node/4', 'name': 'Amausi Industrial Area Gate 2', 'category': 'Industrial area', 'distanceM': 340},
    {'ref': 'way/5', 'name': 'Northern Plastics Ltd.', 'category': 'Factory', 'distanceM': 520},
  ],
};
final reverse = {'village': 'Amausi Industrial Area', 'district': 'Lucknow', 'address': 'Sector B, Amausi Industrial Area, Lucknow'};

int _m = 0;
J media(String kind, int minutes, {String? stage, int? dist, int? durationMs, String? reprintId, int? offsetMs}) => {
      'id': 'm${++_m}', 'kind': kind, 'reprintId': reprintId, 'sha256': 'a3f9c2${_m}e81b4d0c7f5a96e2d8b31c4a7f09e5d6c2b8a1f3e7d9c0b5a4e6f2d81c',
      'sizeBytes': kind.contains('video') ? 214000000 : 2400000, 'mime': kind.contains('video') ? 'video/mp4' : 'image/jpeg',
      'capturedAt': at(minutes), 'durationMs': durationMs, 'source': 'in_app_camera',
      'meta': {if (stage != null) 'stage': stage, if (dist != null) 'distanceM': dist, if (offsetMs != null) 'offsetMs': offsetMs},
      'uploadedBy': 'Ravi Kumar', 'uploadedAt': at(minutes),
    };

final effluentValues = {
  'industry': 'Kanha Dyes & Chemicals Pvt. Ltd.', 'consentNo': 'UPPCB/CTO/2025/11873', 'point': 'Final discharge', 'sampleType': 'Grab',
  'container': 'PET 1 L', 'preservative': 'None (ice box 4 °C)', 'tempC': '31', 'fieldPh': '8.9',
};
final gps = {'lat': 26.771198, 'lng': 80.880171, 'accuracy': 4.2, 'capturedAt': at(6), 'mocked': false};

List<J> events(List<(int, String, String)> e) => [for (final (m, t, msg) in e) {'at': at(m), 'type': t, 'message': msg, 'actor': 'Ravi Kumar'}];

/// One sample in a given state. stage: open | details | location | photos | photos_partial | sealing | sealed | received
J sample(String state, {J? user}) {
  _m = 0;
  final sealed = state == 'sealed' || state == 'received';
  final hasFields = !['open', 'details'].contains(state);
  final hasGps = !['open', 'details', 'location'].contains(state);
  final m = <J>[];
  final prints = <J>[];
  if (hasGps && state != 'photos_none') {
    if (photo) {
      final stages = ['site', 'collection', 'container', 'sealed', 'label_h', 'label_v', 'witness'];
      final upto = state == 'photos_partial' ? 2 : state == 'photos' ? 4 : state == 'sealing' ? 5 : 7;
      for (var i = 0; i < upto; i++) m.add(media('photo', 8 + i * 2, stage: stages[i], dist: [6, 4, 5, 7, 5, 6, 9][i]));
      if (state == 'sealing' || sealed) {
        for (final (i, who) in ['witness', 'collector'].indexed) {
          m.add({...media('signature', 20 + i), 'mime': 'image/png', 'source': 'in_app_signature', 'meta': {'signer': who}});
        }
      }
    } else {
      final n = state == 'photos_partial' ? 1 : 4;
      for (var i = 0; i < n; i++) m.add(media('photo', 8 + i * 2));
      if (sealed) m.add(media('video', 18, durationMs: 534000, offsetMs: 0));
    }
  }
  if (state == 'sealing' || sealed) {
    prints.add({'id': 'p1', 'copy': 'H', 'reprintNo': 0, 'status': 'sent', 'printedAt': at(16), 'printedBy': 'Ravi Kumar', 'printer': 'BT-58 Label printer'});
    prints.add({'id': 'p2', 'copy': 'V', 'reprintNo': 0, 'status': 'sent', 'printedAt': at(16), 'printedBy': 'Ravi Kumar', 'printer': 'BT-58 Label printer'});
  }
  if (state == 'received') {
    if (photo) {
      for (final (i, st) in ['lab_packet', 'lab_seal', 'lab_labels'].indexed) m.add(media('lab_photo', 300 + i, stage: st));
    } else {
      m.add(media('lab_video', 300, durationMs: 212000, offsetMs: 0));
    }
  }
  final ev = events([
    (1, 'created', 'Test EFFLUENT created'),
    (3, 'claimed', 'Test started by Ravi Kumar (PB-OFF-101)'),
    if (hasFields) (5, 'details', 'Sample details saved'),
    if (hasGps) (6, 'gps', 'GPS 26.771198, 80.880171 ±4 m'),
    if (hasGps) for (final x in m.where((x) => x['kind'] == 'photo')) (8, 'photo_uploaded', 'Photo${photo ? ' – ${(x['meta'] as Map)['stage']}' : ''} stored (sha256 ${(x['sha256'] as String).substring(0, 16)}…, 2.40 MB)'),
    if (!photo && sealed) (10, 'device_recording_started', 'RECORDING STARTED'),
    if (prints.isNotEmpty) (16, 'label_printed', 'Label H issued to BT-58 Label printer'),
    if (prints.isNotEmpty) (16, 'label_printed', 'Label V issued to BT-58 Label printer'),
    if (sealed) (19, 'sealed', photo ? 'SAMPLE SEALED · seal hash 7c1e94a0b3d25f68… · seal no. TS-448812 · witness Mohan Lal' : 'SAMPLE SEALED · seal hash 7c1e94a0b3d25f68… · video 6 m from point'),
    if (state == 'received') (300, 'lab_received', 'Received at lab · seal INTACT${photo ? ' · seal no. TS-448812 MATCHES' : ''} · integrity PASS'),
  ]);
  return {
    'id': 's1', 'txnId': 't1', 'txnNo': 'LKO2612-0042', 'regionCode': 'LKO', 'site': site,
    'evidenceMode': mode, 'sealNo': sealed ? (user?['role'] == 'lab' && state != 'received' ? null : 'TS-448812') : null,
    'sealNoHidden': sealed && user?['role'] == 'lab' && state != 'received',
    'witness': sealed && photo ? {'name': 'Mohan Lal', 'designation': 'Plant manager', 'mobile': '9876511111'} : null,
    'pointsRequired': true,
    'points': hasFields ? [
      {'id': 'cp1', 'seq': 1, 'name': 'ETP outlet chamber', 'description': 'Final discharge before the open drain', 'gps': {'lat': 26.771198, 'lng': 80.880171, 'accuracy': 4.2}, 'photoId': 'pp1'},
      {'id': 'cp2', 'seq': 2, 'name': 'Drain 20 m downstream', 'description': null, 'gps': {'lat': 26.771301, 'lng': 80.879988, 'accuracy': 5.0}, 'photoId': state == 'details' ? null : 'pp2'},
    ] : [],
    'point': {'id': 'p1', 'seq': 1, 'name': 'Final discharge drain', 'description': 'Outfall behind the ETP', 'gps': {'lat': 26.771198, 'lng': 80.880171, 'accuracy': 4.2}},
    'testCode': 'EFFLUENT', 'testName': 'Industrial effluent', 'testShort': 'EF', 'testFields': effluentFields,
    'sampleCode': 'LKO2612-0042-EF1', 'status': state == 'open' ? 'open' : sealed ? 'sealed' : 'in_progress', 'step': 1,
    'officer': state == 'open' ? null : {'id': 1, 'name': 'Ravi Kumar', 'empCode': 'PB-OFF-101'},
    'startedAt': at(3), 'fields': hasFields ? effluentValues : {}, 'remarks': hasFields ? 'Dark blue discharge, strong chemical odour; outfall into open drain.' : '',
    'gps': hasGps ? gps : null, 'videoGps': null, 'videoDistanceM': !photo && sealed ? 6 : null,
    'checklist': null, 'sealedAt': sealed ? at(19) : null, 'sealHash': sealed ? '7c1e94a0b3d25f68e19a4c0d2b7f5e3a91c86d4f0b2e7a5c3d1f9e8b6a4c2d0e' : null,
    'media': m, 'prints': prints, 'reprints': <J>[], 'events': ev,
    'labReceipt': state == 'received'
        ? {'by': 'Dr. Meena Rao', 'at': at(300), 'condition': 'intact', 'remark': null, 'integrityOk': true, 'sealNoChecked': photo ? 'TS-448812' : null, 'sealNoMatch': photo ? true : null}
        : null,
    'flags': <String>[],
  };
}

final reprints = [
  {
    'id': 'r1', 'subId': 'y1', 'sampleCode': 'LKO2612-0039-SE1', 'testName': 'Industrial effluent', 'txnNo': 'LKO2612-0039', 'site': 'Sarojini Nagar STP outlet, Sarojini Nagar',
    'seqNo': 1, 'copies': ['V'], 'reason': 'Label V torn while tying the seal in rain', 'status': 'pending', 'requestedBy': {'name': 'Ravi Kumar', 'empCode': 'PB-OFF-101'},
    'requestedAt': at(-30), 'labelsIssued': 2,
  },
  {
    'id': 'r0', 'subId': 'x1', 'sampleCode': 'LKO2612-0041-SW1', 'testName': 'Surface water', 'txnNo': 'LKO2612-0041', 'site': 'Gomti outfall near Daliganj, Daliganj',
    'seqNo': 1, 'copies': ['H'], 'reason': 'Printer ran out of paper half-way through label H', 'status': 'printed', 'requestedBy': {'name': 'Priya Sharma', 'empCode': 'PB-OFF-102'},
    'requestedAt': at(-1450), 'decidedBy': 'Anil Verma', 'decidedAt': at(-1440), 'labelsIssued': 3,
  },
];

final labSamples = [
  {'id': 's1', 'sampleCode': 'LKO2612-0042-EF1', 'sealedAt': at(19), 'testName': 'Industrial effluent', 'site': 'Kanha Dyes & Chemicals Pvt. Ltd., Amausi', 'officer': 'Ravi Kumar', 'received': null, 'evidenceMode': mode},
  {'id': 's2', 'sampleCode': 'LKO2612-0042-GW1', 'sealedAt': at(40), 'testName': 'Groundwater', 'site': 'Kanha Dyes & Chemicals Pvt. Ltd., Amausi', 'officer': 'Priya Sharma', 'received': null, 'evidenceMode': mode},
  {'id': 'x1', 'sampleCode': 'LKO2612-0041-SW1', 'sealedAt': at(-1480), 'testName': 'Surface water', 'site': 'Gomti outfall near Daliganj, Daliganj', 'officer': 'Priya Sharma', 'received': 'intact', 'evidenceMode': mode},
  {'id': 'x2', 'sampleCode': 'LKO2612-0041-SL1', 'sealedAt': at(-1470), 'testName': 'Soil', 'site': 'Gomti outfall near Daliganj, Daliganj', 'officer': 'Priya Sharma', 'received': 'intact', 'evidenceMode': mode},
];

J integrity() => {
      'ok': true,
      'checkedAt': at(290),
      'items': [
        for (var i = 1; i <= (photo ? 7 : 4); i++) {'label': 'Photo', 'ok': true},
        if (!photo) {'label': 'Sealing video', 'ok': true},
        {'label': photo ? 'Sealed record (details, GPS, stage photos, seal no., witness, labels)' : 'Sealed record (details, GPS, photos, video, labels)', 'ok': true},
        {'label': 'Custody log (${photo ? 16 : 14} events, hash-chained)', 'ok': true},
      ],
    };

final filters = {'districts': ['Kanpur Nagar', 'Lucknow', 'Unnao'], 'testTypes': [for (final t in testTypes) {'code': t['code'], 'name': t['name']}]};
