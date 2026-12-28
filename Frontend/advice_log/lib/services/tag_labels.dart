/// The app's own labels (from keywords) in the user's language, so a Dutch
/// journal doesn't show "Poor sleep" or "Knee pain". Labels written by the
/// chat model are already in the user's language.
class TagLabels {
  static const Map<String, String> _nl = {
    'Acne': 'Acne',
    'Ankle swelling': 'Dikke enkels',
    'Foot swelling': 'Dikke voeten',
    'Leg swelling': 'Dikke benen',
    'Anxiety': 'Angst',
    'Appetite': 'Eetlust',
    'Asthma': 'Astma',
    'Blood in stool': 'Bloed bij de ontlasting',
    'Bloating': 'Opgeblazen gevoel',
    'Blood pressure': 'Bloeddruk',
    'Blood glucose': 'Bloedsuiker',
    'Burnout': 'Burn-out',
    'Chest discomfort': 'Klachten op de borst',
    'Cold / flu': 'Verkoudheidsklachten',
    'Cough': 'Hoest',
    'Cravings': 'Trek',
    'Cycling': 'Fietsen',
    'Diarrhoea': 'Diarree',
    'Diet': 'Dieet',
    'Dizziness': 'Duizeligheid',
    'Eating habits': 'Eetgewoonten',
    'Eczema': 'Eczeem',
    'Fatigue': 'Vermoeidheid',
    'Fever': 'Koorts',
    'General note': 'Algemene notitie',
    'App question': 'Vraag over de app',
    'Data question': 'Vraag over mijn gegevens',
    'Question': 'Vraag',
    'About a child': 'Over een kind',
    'Suicidal thoughts': 'Suïcidale gedachten',
    'Headache': 'Hoofdpijn',
    'Hay fever': 'Hooikoorts',
    'Heartburn': 'Maagzuur',
    'Hives': 'Netelroos',
    'Hydration': 'Drinken',
    'Injury': 'Blessure',
    'Insomnia': 'Slapeloosheid',
    'Irritability': 'Prikkelbaarheid',
    'Itching': 'Jeuk',
    'Loneliness': 'Eenzaamheid',
    'Low mood': 'Somberheid',
    'Worrying': 'Piekeren',
    'Medicine': 'Medicijnen',
    'Migraine': 'Migraine',
    'Mood': 'Stemming',
    'Napping': 'Dutjes',
    'Nausea': 'Misselijkheid',
    'Nightmares': 'Nachtmerries',
    'Numbness': 'Gevoelloosheid',
    'Pain': 'Pijn',
    'Palpitations': 'Hartkloppingen',
    'Panic': 'Paniek',
    'Poor sleep': 'Slecht geslapen',
    'Rash': 'Uitslag',
    'Running': 'Hardlopen',
    'Side effects': 'Bijwerkingen',
    'Sore throat': 'Keelpijn',
    'Stomach ache': 'Buikpijn',
    'Period cramps': 'Menstruatiekrampen',
    'Period': 'Menstruatie',
    'Stomach upset': 'Maag- of darmklachten',
    'Stress': 'Stress',
    'Sunburn': 'Zonnebrand',
    'Swimming': 'Zwemmen',
    'Tingling': 'Tintelingen',
    'Vomiting': 'Overgeven',
    'Walking': 'Wandelen',
    'Weight': 'Gewicht',
    'Wheezing': 'Piepende ademhaling',
    'Workout': 'Training',
    'Muscle soreness': 'Spierpijn',
    'Muscle pain': 'Pijn in de spieren',
    'Sport': 'Sport',
    'Physical work': 'Lichamelijk werk',
    'Football': 'Voetbal',
    'Yoga': 'Yoga',
    'Strength training': 'Krachttraining',
    'Food': 'Eten',
    'Caffeine': 'Cafeïne',
    'Alcohol': 'Alcohol',
    'Smoking': 'Roken',
    'Personal best': 'Persoonlijk record',
    'Slept well': 'Goed geslapen',
    'Felt calm': 'Rustig gevoeld',
    'Good mood': 'Goed humeur',
    'Good day': 'Goede dag',
  };

  /// Body parts for "Knee pain" / "Knee injury".
  static const Map<String, String> _partsNl = {
    'Ankle': 'Enkel',
    'Arm': 'Arm',
    'Back': 'Rug',
    'Ear': 'Oor',
    'Elbow': 'Elleboog',
    'Eye': 'Oog',
    'Finger': 'Vinger',
    'Foot': 'Voet',
    'Groin': 'Lies',
    'Hand': 'Hand',
    'Hip': 'Heup',
    'Jaw': 'Kaak',
    'Joint': 'Gewricht',
    'Knee': 'Knie',
    'Shin': 'Scheenbeen',
    'Achilles': 'Achillespees',
    'Calf': 'Kuit',
    'Hamstring': 'Hamstring',
    'Thigh': 'Bovenbeen',
    'Heel': 'Hiel',
    'Leg': 'Been',
    'Lower back': 'Onderrug',
    'Muscle': 'Spier',
    'Neck': 'Nek',
    'Shoulder': 'Schouder',
    'Tooth': 'Kies',
    'Upper back': 'Bovenrug',
    'Wrist': 'Pols',
  };

  /// A body part ("Back") in [languageCode], lower case ("rug").
  static String part(String part, String languageCode) =>
      (languageCode == 'nl' ? _partsNl[part] ?? part : part).toLowerCase();

  /// Labels that named a condition the app can't know ("Cold / flu" from a
  /// blocked nose), shown as what was noticed. The keyword tag stays the
  /// same; entries stored under the old label read the new one.
  static const Map<String, String> renamed = {
    'Cold / flu': 'Cold symptoms',
    'Verkoudheid / griep': 'Verkoudheidsklachten',
  };

  /// [tag] in [languageCode]; unknown labels are returned as they are.
  static String localize(String tag, String languageCode) {
    if (languageCode != 'nl') return renamed[tag] ?? tag;
    // "Food & Caffeine" -> "Eten & Cafeïne".
    if (tag.contains(' & ')) {
      return tag.split(' & ').map((t) => _nl[t] ?? t).join(' & ');
    }
    if (_nl[tag] case final t?) return t;
    final m = RegExp(r'^(.+) (pain|injury)$').firstMatch(tag);
    if (m != null) {
      final part = _partsNl[m[1]];
      if (part != null) {
        return m[2] == 'pain'
            ? '${part}pijn'.replaceFirst('Onderrugpijn', 'Lage rugpijn')
            : '${part}blessure';
      }
    }
    return tag;
  }
}
