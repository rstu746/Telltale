import 'package:advice_log/services/database.dart';

/// A condition pack: what the app knows about one condition the user chose
/// to follow (how its days count, its quick-tap, its report). New packs add
/// a value here and their own file next to this one.
enum PackId { migraine, bloodPressure, period }

/// The packs the user chose, in onboarding or on Me.
abstract final class Packs {
  static const String key = 'packs';

  /// Onboarding's "what do you want to keep track of" answers that a pack
  /// covers.
  static const Map<String, PackId> fromFocus = {
    'headache': PackId.migraine,
    'blood_pressure': PackId.bloodPressure,
    'cycle': PackId.period,
  };

  /// The chosen packs: the user's own choice once they made one on Me,
  /// otherwise what onboarding's focus answers point to.
  static Set<PackId> chosen() {
    final own = Database.getSetting<List>(key);
    if (own != null) {
      return {
        for (final n in own.whereType<String>())
          ...PackId.values.where((p) => p.name == n),
      };
    }
    final focus = Database.getSetting<List>('trackFocus') ?? const [];
    return {
      for (final f in focus.whereType<String>())
        if (fromFocus[f] != null) fromFocus[f]!,
    };
  }

  static bool has(PackId p) => chosen().contains(p);

  static Future<void> set(PackId p, bool on) async {
    final next = {...chosen()};
    on ? next.add(p) : next.remove(p);
    await Database.setSetting(key, [
      for (final v in PackId.values)
        if (next.contains(v)) v.name,
    ]);
  }
}
