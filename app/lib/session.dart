import 'package:flutter/foundation.dart';

import 'api.dart';

class Session extends ChangeNotifier {
  Session._();
  static final Session I = Session._();

  Json? user;
  bool ready = false;

  bool get loggedIn => user != null;
  String get role => (user?['role'] as String?) ?? '';
  int get userId => (user?['id'] as num?)?.toInt() ?? -1;
  String get name => (user?['name'] as String?) ?? '';
  bool get isField => role == 'officer' || role == 'supervisor';
  bool get isSupervisor => role == 'supervisor' || role == 'admin';
  bool get isLab => role == 'lab' || role == 'admin';

  Future<void> restore() async {
    await Api.I.load();
    Api.I.onUnauthorized = () => logout();
    if (Api.I.token != null) {
      try {
        user = await Api.I.getMap('/me');
      } on ApiException catch (e) {
        if (!e.isNetwork) await Api.I.setToken(null);
      }
    }
    ready = true;
    notifyListeners();
  }

  /// OTP step 1. Returns {requestId, channel, sentTo, expiresInSec, testCode?}.
  Future<Json> requestOtp({required String regionCode, required String mobile, bool byEmail = false}) async =>
      Json.from(await Api.I.post('/auth/otp/request', {'regionCode': regionCode, 'mobile': mobile, if (byEmail) 'channel': 'email'}) as Map);

  /// OTP step 2: exchanges the code for a session token.
  Future<void> verifyOtp({required String requestId, required String code}) async {
    final r = await Api.I.post('/auth/otp/verify', {'requestId': requestId, 'code': code, 'client': 'app'}) as Map;
    await Api.I.setToken(r['token'] as String);
    user = Json.from(r['user'] as Map);
    notifyListeners();
  }

  Future<void> logout() async {
    final t = Api.I.token;
    await Api.I.setToken(null);
    if (t != null) Api.I.revoke(t); // end the session on the server too (best effort)
    user = null;
    notifyListeners();
  }
}
