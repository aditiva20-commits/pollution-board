import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../config.dart';
import '../session.dart';
import '../edition.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/picker_field.dart';
import 'settings_screen.dart';

/// Sign-in with regional area + registered mobile number + one-time code (no passwords).
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _mobile = TextEditingController();
  final _code = TextEditingController();
  List<Json> _regions = [];
  String? _region;
  Json _channels = const {};
  Json? _otp; // current OTP request
  String? _error;
  bool _busy = false, _loadingRegions = true;
  int _resendIn = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loadingRegions = true;
      _error = null;
    });
    try {
      final r = await Api.I.getList('/regions');
      Json ch = const {};
      try {
        ch = await Api.I.getMap('/auth/otp/channels');
      } catch (_) {}
      setState(() {
        _regions = r;
        _channels = ch;
        _region ??= r.any((x) => x['code'] == 'LKO') ? 'LKO' : (r.isNotEmpty ? r.first['code'] as String : null);
      });
    } catch (e) {
      setState(() => _error = 'Cannot reach the server: $e');
    } finally {
      if (mounted) setState(() => _loadingRegions = false);
    }
  }

  void _startCountdown() {
    _timer?.cancel();
    setState(() => _resendIn = 30);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _resendIn = _resendIn > 0 ? _resendIn - 1 : 0);
      if (_resendIn == 0) t.cancel();
    });
  }

  Future<void> _send({bool byEmail = false}) async {
    final m = _mobile.text.replaceAll(RegExp(r'\D'), '');
    if (_region == null) return setState(() => _error = 'Choose your regional area');
    if (m.length != 10) return setState(() => _error = 'Enter your 10-digit registered mobile number');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await Session.I.requestOtp(regionCode: _region!, mobile: m, byEmail: byEmail);
      setState(() {
        _otp = r;
        _code.text = '';
      });
      _startCountdown();
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    final c = _code.text.replaceAll(RegExp(r'\D'), '');
    if (c.length < 4) return setState(() => _error = 'Enter the code');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Session.I.verifyOtp(requestId: _otp!['requestId'] as String, code: c);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final otp = _otp;
    return Scaffold(
      backgroundColor: Gov.page,
      body: SingleChildScrollView(
        child: Column(children: [
          // ── header ──
          Container(
            width: double.infinity,
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Gov.navyDark, Gov.navy]),
            ),
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                const TricolourBar(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 26, 20, 64),
                  child: Column(children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle,
                          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 16, offset: const Offset(0, 6))]),
                      child: const ClipOval(child: AppLogo(size: 84)),
                    ),
                    const SizedBox(height: 14),
                    Text(AppConfig.appName, textAlign: TextAlign.center,
                        style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: 0.3)),
                    const SizedBox(height: 4),
                    const Text('Environment monitoring · Sample collection & chain of custody', textAlign: TextAlign.center,
                        style: TextStyle(color: Color(0xFFC9D3F2), fontSize: 13)),
                    const SizedBox(height: 10),
                    Pill(Edition.tagline.toUpperCase(), icon: Edition.isPhoto ? Icons.photo_camera : Icons.videocam, bg: const Color(0x33FFFFFF), fg: Colors.white),
                  ]),
                ),
              ]),
            ),
          ),
          // ── sign-in card ──
          Transform.translate(
            offset: const Offset(0, -44),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Card(
                      elevation: 6,
                      shadowColor: const Color(0x3313286B),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 20, 18, 14),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Row(children: [
                            Container(width: 4, height: 22, color: Gov.saffron),
                            const SizedBox(width: 8),
                            Text(otp == null ? 'Officer sign in' : 'Verify one-time code',
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Gov.navy)),
                          ]),
                          const SizedBox(height: 4),
                          Text(otp == null ? 'Use your regional area and registered mobile number.' : 'Enter the code to continue.',
                              style: const TextStyle(color: Gov.muted, fontSize: 13)),
                          const SizedBox(height: 16),
                if (otp == null) ...[
                  if (_loadingRegions)
                    const LinearProgressIndicator()
                  else
                    PickerField<String>(
                      label: 'Regional office',
                      sheetTitle: 'Choose your regional office',
                      icon: Icons.account_balance_outlined,
                      value: _region,
                      options: [
                        for (final r in _regions)
                          PickOption(r['code'] as String, officeName(r['name'] as String), subtitle: r['address'] as String?, badge: r['code'] as String),
                      ],
                      onChanged: (v) => setState(() => _region = v),
                    ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _mobile,
                    keyboardType: TextInputType.phone,
                    maxLength: 10,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(labelText: 'Registered mobile number', prefixIcon: Icon(Icons.phone_android), prefixText: '+91 ', counterText: ''),
                    onSubmitted: (_) => _send(),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: _busy || _loadingRegions ? null : _send, child: Text(_busy ? 'Sending…' : 'Send code')),
                  if (_channels['email'] == true && _channels['sms'] == true)
                    TextButton(onPressed: _busy ? null : () => _send(byEmail: true), child: const Text('Send the code to my email instead')),
                ] else ...[
                  Text(
                    otp['channel'] == 'test'
                        ? 'Test mode – no SMS or email is set up on the server yet.'
                        : otp['channel'] == 'fixed'
                            ? 'Enter the sign-in code.'
                            : otp['channel'] == 'personal'
                            ? 'Enter your personal ${otp['codeLength'] ?? 6}-digit sign-in code (given to you by the administrator).'
                            : 'We sent a ${otp['codeLength'] ?? 6}-digit code to ${otp['sentTo']}${otp['channel'] == 'email' ? ' (email)' : ''}.',
                    textAlign: TextAlign.center,
                  ),
                  if (otp['notice'] != null) ...[
                    const SizedBox(height: 10),
                    FlagBox('${otp['notice']}. Temporary: anyone who knows a registered mobile number can sign in until SMS is set up.'),
                  ],
                  if (otp['testCode'] != null) ...[
                    const SizedBox(height: 10),
                    FlagBox('Your code is ${otp['testCode']}. Test mode lets anyone who knows your mobile number sign in – set up SMS or email before real use.'),
                  ],
                  const SizedBox(height: 14),
                  TextField(
                    controller: _code,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    textAlign: TextAlign.center,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: const TextStyle(fontSize: 28, letterSpacing: 10, fontWeight: FontWeight.w700),
                    decoration: const InputDecoration(labelText: 'Sign-in code', counterText: ''),
                    onChanged: (v) {
                      if (v.length == ((otp['codeLength'] as num?)?.toInt() ?? 6) && !_busy) _verify();
                    },
                  ),
                  const SizedBox(height: 14),
                  FilledButton(onPressed: _busy ? null : _verify, child: Text(_busy ? 'Checking…' : 'Sign in')),
                  Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    TextButton(
                      onPressed: () => setState(() {
                        _otp = null;
                        _error = null;
                      }),
                      child: const Text('Change number'),
                    ),
                    TextButton(onPressed: _resendIn > 0 || _busy ? null : _send, child: Text(_resendIn > 0 ? 'Resend in $_resendIn s' : 'Resend code')),
                  ]),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: t.colorScheme.error, fontWeight: FontWeight.w600)),
                  if (_regions.isEmpty) TextButton(onPressed: _load, child: const Text('Retry')),
                ],

                const SizedBox(height: 8),
                TextButton.icon(
                  icon: const Icon(Icons.dns_outlined),
                  label: Text('Server: ${Api.I.baseUrl}', overflow: TextOverflow.ellipsis),
                  onPressed: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()));
                    if (mounted) _load();
                  },
                ),
                if (AppConfig.showDemoAccounts && otp == null) ...[
                  const SizedBox(height: 8),
                  Text('Demo accounts (fills region and mobile)', style: t.textTheme.labelLarge),
                  const SizedBox(height: 6),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final a in AppConfig.demoAccounts)
                      ActionChip(
                        label: Text(a.$1),
                        onPressed: () => setState(() {
                          if (_regions.any((r) => r['code'] == a.$2)) _region = a.$2;
                          _mobile.text = a.$3;
                        }),
                      ),
                  ]),
                ],

                        ]),
                      ),
                    ),
                    const OfficialFooter(),
                  ]),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
