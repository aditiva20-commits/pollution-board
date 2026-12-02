import 'package:flutter/material.dart';

import '../api.dart';
import '../util.dart';
import '../widgets/common.dart';
import 'txn_screen.dart';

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

  @override
  void initState() {
    super.initState();
    _load();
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

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_selected.isEmpty) {
      showMsg(context, 'Choose at least one test', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final t = Json.from(await Api.I.post('/transactions', {
        for (final e in _c.entries) e.key: e.value.text.trim(),
        'purpose': _purpose,
        'tests': _selected.toList(),
      }) as Map);
      if (!mounted) return;
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => TxnScreen(txnId: t['id'] as String)));
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(String key, String label, {bool required = false, TextInputType? type, int? maxLength}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
          controller: _c[key],
          keyboardType: type,
          maxLength: maxLength,
          decoration: InputDecoration(labelText: required ? '$label *' : label, counterText: ''),
          validator: required ? (v) => (v ?? '').trim().isEmpty ? '$label is required' : null : null,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('New sample collection')),
      body: AsyncBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        builder: () => Form(
          key: _form,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            SectionCard(
              title: 'Site',
              child: Column(children: [
                _field('siteName', 'Site / industry / water body', required: true),
                _field('ownerName', 'Owner / occupier / contact person'),
                _field('ownerMobile', 'Contact mobile', type: TextInputType.phone, maxLength: 10),
                _field('village', 'Village / locality', required: true),
                _field('district', 'District', required: true),
                _field('address', 'Address / landmark'),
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
