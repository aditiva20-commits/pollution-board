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

  Future<void> login({required String regionCode, required String email, required String mobile, required String password}) async {
    final r = await Api.I.post('/auth/login', {'regionCode': regionCode, 'email': email, 'mobile': mobile, 'password': password}) as Map;
    await Api.I.setToken(r['token'] as String);
    user = Json.from(r['user'] as Map);
    notifyListeners();
  }

  Future<void> logout() async {
    await Api.I.setToken(null);
    user = null;
    notifyListeners();
  }
}
