import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../api.dart';

/// Fallback when the server cannot reach the map services: the phone asks OpenStreetMap (Overpass)
/// directly over its own mobile network. Same query and categories as the server (backend/src/places.js).
class OsmDirect {
  static const _servers = [
    'https://overpass-api.de/api/interpreter',
    'https://overpass.private.coffee/api/interpreter',
    'https://maps.mail.ru/osm/tools/overpass/api/interpreter',
  ];

  static String _query(double lat, double lng, int r) {
    final a = '(around:$r,$lat,$lng)';
    return '[out:json][timeout:20];('
        'nwr$a["name"]["man_made"~"^(works|wastewater_plant|water_works|chimney)\$"];'
        'nwr$a["name"]["industrial"];'
        'nwr$a["name"]["landuse"~"^(industrial|commercial|landfill)\$"];'
        'nwr$a["name"]["amenity"~"^(hospital|clinic|fuel|marketplace|school|college|university|restaurant|waste_disposal|recycling)\$"];'
        'nwr$a["name"]["tourism"~"^(hotel|guest_house)\$"];'
        'nwr$a["name"]["craft"];nwr$a["name"]["office"];nwr$a["name"]["shop"];'
        'nwr$a["name"]["building"~"^(industrial|warehouse|factory|commercial|hospital)\$"];'
        ');out center tags 120;';
  }

  static const _cat = <String, Map<String, String>?>{
    'man_made': {'works': 'Factory / works', 'wastewater_plant': 'Wastewater treatment plant', 'water_works': 'Water works', 'chimney': 'Chimney'},
    'industrial': null,
    'landuse': {'industrial': 'Industrial area', 'commercial': 'Commercial area', 'landfill': 'Landfill'},
    'amenity': {'hospital': 'Hospital', 'clinic': 'Clinic', 'fuel': 'Fuel station', 'marketplace': 'Market', 'school': 'School', 'college': 'College',
      'university': 'University', 'restaurant': 'Restaurant', 'waste_disposal': 'Waste disposal', 'recycling': 'Recycling'},
    'tourism': {'hotel': 'Hotel', 'guest_house': 'Guest house'},
    'craft': null, 'office': null, 'shop': null,
    'building': {'industrial': 'Industrial building', 'warehouse': 'Warehouse', 'factory': 'Factory', 'commercial': 'Commercial building', 'hospital': 'Hospital'},
  };
  static const _generic = {'industrial': 'Industrial', 'craft': 'Workshop', 'office': 'Office', 'shop': 'Shop'};

  static String _category(Map tags) {
    for (final e in _cat.entries) {
      final v = tags[e.key];
      if (v is! String) continue;
      if (e.value != null && e.value![v] != null) return e.value![v]!;
      final g = _generic[e.key];
      if (g != null) return v == 'yes' ? g : '$g: ${v.replaceAll('_', ' ')}';
    }
    return 'Place';
  }

  static double _dist(double la1, double lo1, double la2, double lo2) {
    const r = 6371000.0;
    final dLa = (la2 - la1) * math.pi / 180, dLo = (lo2 - lo1) * math.pi / 180;
    final h = math.sin(dLa / 2) * math.sin(dLa / 2) + math.cos(la1 * math.pi / 180) * math.cos(la2 * math.pi / 180) * math.sin(dLo / 2) * math.sin(dLo / 2);
    return 2 * r * math.asin(math.sqrt(h));
  }

  static Future<List<Json>> nearby(double lat, double lng, int radius) async {
    Object? lastErr;
    for (final url in _servers) {
      try {
        final res = await http
            .post(Uri.parse(url), headers: {'Content-Type': 'application/x-www-form-urlencoded', 'Accept': 'application/json'},
                body: 'data=${Uri.encodeQueryComponent(_query(lat, lng, radius))}')
            .timeout(const Duration(seconds: 25));
        if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
        final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map;
        final seen = <String>{};
        final out = <Json>[];
        for (final e in (j['elements'] as List? ?? const []).cast<Map>()) {
          final tags = (e['tags'] as Map?) ?? const {};
          final name = (tags['name'] as String?)?.trim();
          final la = (e['lat'] ?? (e['center'] as Map?)?['lat']) as num?;
          final lo = (e['lon'] ?? (e['center'] as Map?)?['lon']) as num?;
          if (name == null || name.isEmpty || la == null || lo == null || !seen.add(name.toLowerCase())) continue;
          out.add({
            'ref': 'osm:${e['type']}/${e['id']}', 'name': name, 'category': _category(tags),
            'distanceM': _dist(lat, lng, la.toDouble(), lo.toDouble()).round(), 'lat': la, 'lng': lo,
          });
        }
        out.sort((a, b) => (a['distanceM'] as int).compareTo(b['distanceM'] as int));
        return out.take(60).toList();
      } catch (e) {
        lastErr = e;
      }
    }
    throw Exception('Nearby places unavailable ($lastErr) – choose "Other" and type the establishment');
  }
}
