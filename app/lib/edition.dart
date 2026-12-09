/// Which app this build is. One code base produces two separately installable apps:
///   flutter build apk                              → Pollution Board (video evidence)
///   flutter build apk --dart-define=EDITION=photo  → Pollution Board Photo (photo evidence, no video)
/// A sample always follows the process it was created with, so either app can open any sample.
class Edition {
  static const id = String.fromEnvironment('EDITION', defaultValue: 'video');
  static const isPhoto = id == 'photo';
  static const appName = isPhoto ? 'Pollution Board Photo' : 'Pollution Board';
  static const tagline = isPhoto ? 'Photo evidence edition' : 'Video evidence edition';
  static const evidenceMode = isPhoto ? 'photo' : 'video';
}
