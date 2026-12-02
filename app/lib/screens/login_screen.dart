import 'package:flutter/material.dart';

import '../api.dart';
import '../config.dart';
import '../session.dart';
import '../util.dart';
import '../widgets/common.dart';
import 'settings_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _mobile = TextEditingController();
  final _pass = TextEditingController();
  List<Json> _regions = [];
  String? _region;
  String? _error;
  bool _busy = false, _loadingRegions = true, _hide = true;

  @override
  void initState() {
    super.initState();
    _loadRegions();
  }

  Future<void> _loadRegions() async {
    setState(() {
      _loadingRegions = true;
      _error = null;
    });
    try {
      final r = await Api.I.getList('/regions');
      setState(() {
        _regions = r;
        _region ??= r.isNotEmpty ? r.first['code'] as String : null;
      });
    } catch (e) {
      setState(() => _error = 'Cannot load regional areas: $e');
    } finally {
      if (mounted) setState(() => _loadingRegions = false);
    }
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate() || _region == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Session.I.login(regionCode: _region!, email: _email.text.trim(), mobile: _mobile.text.trim(), password: _pass.text);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Form(
                key: _form,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Center(child: AppLogo(size: 96)),
                  const SizedBox(height: 14),
                  Text(AppConfig.appName, textAlign: TextAlign.center, style: t.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, color: t.colorScheme.primary)),
                  Text('Sample collection & chain of custody', textAlign: TextAlign.center, style: t.textTheme.bodyLarge),
                  const SizedBox(height: 24),
                  if (_loadingRegions)
                    const LinearProgressIndicator()
                  else
                    DropdownButtonFormField<String>(
                      value: _region,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Regional area', prefixIcon: Icon(Icons.map_outlined)),
                      items: [for (final r in _regions) DropdownMenuItem(value: r['code'] as String, child: Text(r['name'] as String))],
                      onChanged: (v) => setState(() => _region = v),
                      validator: (v) => v == null ? 'Choose your regional area' : null,
                    ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(labelText: 'Official email', prefixIcon: Icon(Icons.email_outlined)),
                    validator: (v) => (v ?? '').contains('@') ? null : 'Enter your official email',
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _mobile,
                    keyboardType: TextInputType.phone,
                    maxLength: 10,
                    decoration: const InputDecoration(labelText: 'Mobile number', prefixIcon: Icon(Icons.phone_android), counterText: ''),
                    validator: (v) => RegExp(r'^\d{10}$').hasMatch((v ?? '').trim()) ? null : 'Enter the 10-digit mobile number',
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _pass,
                    obscureText: _hide,
                    autofillHints: const [AutofillHints.password],
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(icon: Icon(_hide ? Icons.visibility : Icons.visibility_off), onPressed: () => setState(() => _hide = !_hide)),
                    ),
                    validator: (v) => (v ?? '').isEmpty ? 'Enter your password' : null,
                    onFieldSubmitted: (_) => _submit(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: TextStyle(color: t.colorScheme.error, fontWeight: FontWeight.w600)),
                    if (_regions.isEmpty) TextButton(onPressed: _loadRegions, child: const Text('Retry')),
                  ],
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Text('Sign in'),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    icon: const Icon(Icons.dns_outlined),
                    label: Text('Server: ${Api.I.baseUrl}', overflow: TextOverflow.ellipsis),
                    onPressed: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()));
                      if (mounted) _loadRegions();
                    },
                  ),
                  if (AppConfig.showDemoAccounts) ...[
                    const SizedBox(height: 12),
                    Text('Demo accounts (password ${AppConfig.demoPassword})', style: t.textTheme.labelLarge),
                    const SizedBox(height: 6),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final a in AppConfig.demoAccounts)
                        ActionChip(
                          label: Text(a.$1),
                          onPressed: () => setState(() {
                            if (_regions.any((r) => r['code'] == a.$2)) _region = a.$2;
                            _email.text = a.$3;
                            _mobile.text = a.$4;
                            _pass.text = AppConfig.demoPassword;
                          }),
                        ),
                    ]),
                  ],
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
