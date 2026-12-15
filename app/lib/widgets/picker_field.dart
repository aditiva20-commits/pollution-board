import 'package:flutter/material.dart';

import '../theme.dart';

/// "Regional Office – Lucknow" → "Lucknow".
String officeName(String n) => n.replaceFirst(RegExp(r'^Regional Office\s*[–-]\s*'), '');

/// One choice of a [PickerField].
class PickOption<T> {
  final T value;
  final String title;
  final String? subtitle;
  final String? badge; // short code shown in a circle (e.g. LKO)
  const PickOption(this.value, this.title, {this.subtitle, this.badge});
}

class _Picked<T> {
  final T value;
  const _Picked(this.value);
}

/// A standard select field: looks like the other inputs and opens one tidy bottom sheet with
/// the choices (and a search box when the list is long). Only one picker can be open at a time.
class PickerField<T> extends StatelessWidget {
  final String label;
  final IconData? icon;
  final T? value;
  final List<PickOption<T>> options;
  final ValueChanged<T?> onChanged;
  final String? sheetTitle;
  final String? placeholder;
  final FormFieldValidator<T>? validator;
  const PickerField({
    super.key,
    required this.label,
    required this.options,
    required this.value,
    required this.onChanged,
    this.icon,
    this.sheetTitle,
    this.placeholder,
    this.validator,
  });

  @override
  Widget build(BuildContext context) {
    return FormField<T>(
      initialValue: value,
      validator: validator,
      builder: (st) {
        final cur = options.where((o) => o.value == st.value).firstOrNull;
        return InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () async {
            FocusScope.of(context).unfocus();
            final r = await showPicker<T>(context, title: sheetTitle ?? label, options: options, selected: st.value);
            if (r == null) return;
            st.didChange(r.value);
            onChanged(r.value);
          },
          child: InputDecorator(
            isEmpty: cur == null && placeholder == null,
            decoration: InputDecoration(
              labelText: label,
              prefixIcon: icon == null ? null : Icon(icon),
              suffixIcon: const Icon(Icons.keyboard_arrow_down_rounded),
              errorText: st.errorText,
            ),
            child: cur == null && placeholder == null
                ? null
                : Text(
                    cur == null ? placeholder! : (cur.badge != null ? '${cur.title}  ·  ${cur.badge}' : cur.title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 16, color: cur == null ? Gov.muted : null),
                  ),
          ),
        );
      },
    );
  }
}

/// Opens the choice sheet; returns the chosen option (null when dismissed).
Future<_Picked<T>?> showPicker<T>(BuildContext context, {required String title, required List<PickOption<T>> options, T? selected}) {
  return showModalBottomSheet<_Picked<T>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => _PickerSheet<T>(title: title, options: options, selected: selected),
  );
}

class _PickerSheet<T> extends StatefulWidget {
  final String title;
  final List<PickOption<T>> options;
  final T? selected;
  const _PickerSheet({required this.title, required this.options, this.selected});
  @override
  State<_PickerSheet<T>> createState() => _PickerSheetState<T>();
}

class _PickerSheetState<T> extends State<_PickerSheet<T>> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final long = widget.options.length > 8;
    final q = _q.trim().toLowerCase();
    final list = q.isEmpty
        ? widget.options
        : widget.options.where((o) => '${o.title} ${o.subtitle ?? ''} ${o.badge ?? ''}'.toLowerCase().contains(q)).toList();
    final h = MediaQuery.sizeOf(context).height;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: h * (long ? 0.85 : 0.7)),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Gov.navy)),
          ),
          if (long)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                onChanged: (v) => setState(() => _q = v),
                decoration: const InputDecoration(hintText: 'Search', prefixIcon: Icon(Icons.search), isDense: true),
              ),
            ),
          const Divider(height: 1),
          Flexible(
            child: list.isEmpty
                ? const Padding(padding: EdgeInsets.all(24), child: Text('No match', textAlign: TextAlign.center, style: TextStyle(color: Gov.muted)))
                : ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const Divider(height: 1, indent: 72),
                    itemBuilder: (_, i) {
                      final o = list[i];
                      final sel = o.value == widget.selected;
                      return ListTile(
                        selected: sel,
                        selectedTileColor: Gov.navySoft,
                        selectedColor: Gov.navy,
                        leading: o.badge == null
                            ? null
                            : CircleAvatar(
                                radius: 22,
                                backgroundColor: sel ? Gov.navy : Gov.navySoft,
                                child: Text(o.badge!, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: sel ? Colors.white : Gov.navy)),
                              ),
                        title: Text(o.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: o.subtitle == null || o.subtitle!.isEmpty
                            ? null
                            : Text(o.subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: Gov.muted)),
                        trailing: sel ? const Icon(Icons.check_circle, color: Gov.green) : null,
                        onTap: () => Navigator.pop(context, _Picked<T>(o.value)),
                      );
                    },
                  ),
          ),
          SizedBox(height: MediaQuery.paddingOf(context).bottom + 8),
        ]),
      ),
    );
  }
}
