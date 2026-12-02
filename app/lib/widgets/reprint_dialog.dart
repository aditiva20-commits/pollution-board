import 'package:flutter/material.dart';

import '../api.dart';
import '../util.dart';

/// Ask a supervisor for permission to print label(s) again. Returns true if the request was sent.
Future<bool> requestReprintDialog(BuildContext context, String subId, {int? videoOffsetMs}) async {
  final reason = TextEditingController();
  var copies = 'V';
  String? error;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: const Text('Request label reprint'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('A label that was already printed can only be printed again after a supervisor approves. Your reason is kept in the custody record.'),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'H', label: Text('Label H')),
                ButtonSegment(value: 'V', label: Text('Label V')),
                ButtonSegment(value: 'HV', label: Text('Both')),
              ],
              selected: {copies},
              onSelectionChanged: (s) => setS(() => copies = s.first),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reason,
              maxLines: 3,
              decoration: InputDecoration(labelText: 'Reason', hintText: 'e.g. Label V torn while tying the seal in rain', errorText: error),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (reason.text.trim().length < 10) {
                setS(() => error = 'Describe the reason (at least 10 characters)');
                return;
              }
              Navigator.pop(c, true);
            },
            child: const Text('Send for approval'),
          ),
        ],
      ),
    ),
  );
  if (ok != true) return false;
  try {
    await Api.I.post('/subs/$subId/reprints', {
      'copies': copies.split(''),
      'reason': reason.text.trim(),
      if (videoOffsetMs != null) 'videoOffsetMs': videoOffsetMs,
    });
    if (context.mounted) showMsg(context, 'Sent to your supervisor for approval');
    return true;
  } catch (e) {
    if (context.mounted) showMsg(context, e, error: true);
    return false;
  }
}
