/// Build-time settings. Override with --dart-define, e.g.
///   flutter build apk --dart-define=API_BASE=https://pb.example.gov.in/api --dart-define=SHOW_DEMO=false
import 'edition.dart';

class AppConfig {
  static const appName = Edition.appName;

  /// Default server; users can change it on the login screen (Server settings).
  /// Hosted on Render (free plan). For a local server use e.g. http://10.0.2.2:8080/api (Android emulator).
  static const defaultApiBase = String.fromEnvironment('API_BASE', defaultValue: 'https://pollution-board-api.onrender.com/api');

  /// Show the demo account list on the login screen.
  static const showDemoAccounts = bool.fromEnvironment('SHOW_DEMO', defaultValue: true);

  static const minPhotos = 2;
  static const maxPhotos = 15;
  static const photoMaxBytes = 3 * 1024 * 1024;
  static const gpsMaxAccuracyM = 100.0;

  static const sealChecklist = <String, String>{
    'sampleCollected': 'Sample collected on camera',
    'packedAndSealed': 'Sample packed and sealed on camera',
    'labelHApplied': 'Label H applied horizontally',
    'labelVApplied': 'Label V applied vertically',
  };
  static const reprintChecklist = <String, String>{
    'damagedShown': 'Damaged label shown on camera',
    'sealIntact': 'Seal shown intact on camera',
    'newApplied': 'New label(s) applied on camera',
  };

  /// Quick-fill for the demo users (region + registered mobile). Sign-in still needs the one-time code.
  static const demoAccounts = [
    ('Ravi Kumar · Officer', 'LKO', '9876500001'),
    ('Priya Sharma · Officer', 'LKO', '9876500002'),
    ('Anil Verma · Supervisor', 'LKO', '9876500009'),
    ('Dr. Meena Rao · Lab', 'LKO', '9876500010'),
  ];

  static const labChecklist = <String, String>{
    'packetShown': 'Packet shown from all sides on camera',
    'labelH': 'Label H intact and readable',
    'labelV': 'Label V intact and readable',
    'sealChecked': 'Seal checked for tampering on camera',
  };
}
