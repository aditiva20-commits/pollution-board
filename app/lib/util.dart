import 'package:flutter/material.dart';

const _mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _2(int n) => n.toString().padLeft(2, '0');

String fmtDate(Object? isoOrDate) {
  DateTime? d;
  if (isoOrDate is DateTime) d = isoOrDate;
  if (isoOrDate is String) d = DateTime.tryParse(isoOrDate);
  if (d == null) return '—';
  d = d.toLocal();
  return '${_2(d.day)} ${_mon[d.month - 1]} ${d.year}, ${_2(d.hour)}:${_2(d.minute)}';
}

String fmtClock(DateTime d) => '${_2(d.hour)}:${_2(d.minute)}:${_2(d.second)}';

String fmtDur(Duration d) => '${_2(d.inMinutes)}:${_2(d.inSeconds % 60)}';

String fmtGeo(Map? g) {
  if (g == null || g['lat'] == null) return 'No GPS';
  final lat = (g['lat'] as num).toDouble(), lng = (g['lng'] as num).toDouble();
  final acc = g['accuracy'] as num?;
  return '${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}${acc != null ? ' ±${acc.round()} m' : ''}';
}

String shortHash(Object? h) {
  final s = h?.toString() ?? '';
  return s.length > 20 ? '${s.substring(0, 12)}…${s.substring(s.length - 6)}' : s;
}

String fmtSize(num bytes) => bytes > 1048576 ? '${(bytes / 1048576).toStringAsFixed(1)} MB' : '${(bytes / 1024).toStringAsFixed(0)} KB';

void showMsg(BuildContext context, Object message, {bool error = false}) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(
    content: Text(message.toString()),
    backgroundColor: error ? Theme.of(context).colorScheme.error : null,
    behavior: SnackBarBehavior.floating,
  ));
}

Future<bool> confirm(BuildContext context, String title, String body, {String ok = 'OK', bool danger = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error) : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return r == true;
}
