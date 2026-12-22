import 'package:flutter/material.dart';

import '../../core/districts.dart';
import '../../core/theme.dart';
import '../../l10n/l10n.dart';

/// A district in the user's language ("Okara" / "اوکاڑہ"); an unknown or empty name is shown as it is or "-".
String districtLabel(BuildContext context, String? name) {
  final d = Districts.byName(name);
  if (d == null) return (name == null || name.isEmpty) ? '-' : name;
  return d.label(Localizations.localeOf(context).languageCode);
}

/// Opens the searchable list of districts and returns the one picked, or null when closed.
Future<District?> pickDistrict(BuildContext context, {String? current}) => showModalBottomSheet<District>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _DistrictSheet(current: current),
    );

/// Looks like a drop-down field. Tapping it opens the search list; only a listed district can be chosen.
class DistrictField extends StatelessWidget {
  const DistrictField({super.key, required this.value, required this.onChanged, this.error});

  /// The saved (English) district name, or null.
  final String? value;
  final ValueChanged<String> onChanged;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final picked = Districts.byName(value);
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.input),
      onTap: () async {
        final d = await pickDistrict(context, current: value);
        if (d != null) onChanged(d.name);
      },
      child: InputDecorator(
        isEmpty: picked == null,
        decoration: InputDecoration(
          labelText: context.tr('district'),
          hintText: context.tr('pick_district'),
          errorText: error,
          prefixIcon: const Icon(Icons.location_city),
          suffixIcon: const Icon(Icons.arrow_drop_down),
        ),
        child: picked == null ? null : Text(districtLabel(context, picked.name)),
      ),
    );
  }
}

class _DistrictSheet extends StatefulWidget {
  const _DistrictSheet({this.current});
  final String? current;
  @override
  State<_DistrictSheet> createState() => _DistrictSheetState();
}

class _DistrictSheetState extends State<_DistrictSheet> {
  final _query = TextEditingController();
  late List<District> _results = _initial();

  /// With nothing typed: Okara (the project's market) first, then every district by province.
  static List<District> _initial() {
    final okara = Districts.byName('Okara')!;
    return [okara, ...Districts.all.where((d) => d != okara)];
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _search(String q) => setState(() => _results = q.trim().isEmpty ? _initial() : Districts.search(q));

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final lang = Localizations.localeOf(context).languageCode;
    return FractionallySizedBox(
      heightFactor: 0.9,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(context.tr('pick_district'), style: Theme.of(context).textTheme.titleMedium),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _query,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: _search,
              onSubmitted: (_) {
                if (_results.length == 1) Navigator.pop(context, _results.first);
              },
              decoration: InputDecoration(
                hintText: context.tr('search_district_hint'),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _query.clear();
                          _search('');
                        },
                      ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _results.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(context.tr('no_district_found'),
                          textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary)),
                    ),
                  )
                : ListView.builder(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: _results.length,
                    itemBuilder: (context, i) {
                      final d = _results[i];
                      final selected = d.name == widget.current;
                      final province = lang == 'ur' ? (Districts.provinceUrdu[d.province] ?? d.province) : d.province;
                      return ListTile(
                        dense: true,
                        title: Text(d.label(lang), style: TextStyle(fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
                        subtitle: Text('${lang == 'ur' ? d.name : d.urdu}  ·  $province',
                            style: TextStyle(color: c.textSecondary, fontSize: 12)),
                        trailing: selected ? Icon(Icons.check, color: c.primary) : null,
                        onTap: () => Navigator.pop(context, d),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}
