import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../api.dart';
import '../demo.dart';
import '../util.dart';

/// Downloads the filled test requisition ("proforma") with the acknowledgement of where,
/// when and by whom the sample was collected, and opens the share / save sheet.
class ProformaButton extends StatefulWidget {
  final String subId;
  final String code;
  const ProformaButton({super.key, required this.subId, required this.code});
  @override
  State<ProformaButton> createState() => _ProformaButtonState();
}

class _ProformaButtonState extends State<ProformaButton> {
  bool _busy = false;

  Future<void> _go() async {
    if (Demo.on) return;
    setState(() => _busy = true);
    try {
      final pdf = await Api.I.getBytes('/subs/${widget.subId}/proforma.pdf');
      await Printing.sharePdf(bytes: pdf, filename: 'Proforma-${widget.code}.pdf');
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        onPressed: _busy ? null : _go,
        icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.picture_as_pdf_outlined),
        label: const Text('Download proforma (PDF)'),
      );
}
