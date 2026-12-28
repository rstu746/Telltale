import 'package:advice_log/services/care_country.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// One self-contained Settings row: where the user lives, for the units
/// (miles or kilometres). Guessed from the phone until they pick one.
class CountryTile extends StatefulWidget {
  const CountryTile({super.key});

  @override
  State<CountryTile> createState() => _CountryTileState();
}

class _CountryTileState extends State<CountryTile> {
  static String _name(CareCountry c) => 'country.${c.name}.name'.tr();

  Future<void> _pick() async {
    final current = CareCountry.current;
    final picked = await showDialog<CareCountry>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('country.pick_title'.tr()),
        children: [
          for (final c in CareCountry.values)
            ListTile(
              key: Key('country_${c.name}'),
              leading: Icon(
                c == current
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              title: Text(_name(c)),
              onTap: () => Navigator.of(context).pop(c),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await CareCountry.choose(picked);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = CareCountry.current;
    return ListTile(
      key: const Key('country_tile'),
      leading: const Icon(Icons.public),
      title: Text('country.title'.tr()),
      subtitle: Text(
        [
          '${_name(c)} · ${'country.explain'.tr()}',
          if (!CareCountry.chosen) 'country.guessed'.tr(),
        ].join('\n'),
      ),
      isThreeLine: !CareCountry.chosen,
      onTap: _pick,
    );
  }
}
