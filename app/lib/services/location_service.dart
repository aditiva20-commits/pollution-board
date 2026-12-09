import 'package:geolocator/geolocator.dart';

import '../demo.dart';

class GeoFix {
  final double lat, lng, accuracy;
  final DateTime at;
  final bool mocked;
  GeoFix(this.lat, this.lng, this.accuracy, this.at, this.mocked);
  Map<String, dynamic> toJson() =>
      {'lat': lat, 'lng': lng, 'accuracy': accuracy, 'capturedAt': at.toUtc().toIso8601String(), 'mocked': mocked};
}

class LocationService {
  /// Reads a fresh, high-accuracy fix from the device. Never accepts typed coordinates.
  static Future<GeoFix> current({Duration timeout = const Duration(seconds: 30)}) async {
    if (Demo.on) return GeoFix(26.871153, 80.930214, 4.8, DateTime.now(), false);
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw Exception('Location is turned off. Turn on GPS / Location and try again.');
    }
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    if (p == LocationPermission.denied) throw Exception('Location permission is required to record the sample point.');
    if (p == LocationPermission.deniedForever) {
      throw Exception('Location permission is blocked. Allow it in the phone Settings for Pollution Board.');
    }
    final pos = await Geolocator.getCurrentPosition(
      locationSettings: LocationSettings(accuracy: LocationAccuracy.best, timeLimit: timeout),
    );
    return GeoFix(pos.latitude, pos.longitude, pos.accuracy, pos.timestamp, pos.isMocked);
  }
}
