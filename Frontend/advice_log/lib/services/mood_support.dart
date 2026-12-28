import 'package:advice_log/services/text_utils.dart';

/// Low mood that lasts: logged on several days, or said to have gone on for
/// a few days or weeks. Then one calm line a day says where to get support
/// (the GP, a listening line, the crisis line for dark thoughts), and the
/// app asks how long it has been going on if that isn't known yet. It never
/// says what the mood is or where it comes from.
class MoodSupport {
  const MoodSupport._();

  /// Days with low mood in the last two weeks before the line is added.
  static const int minDays = 3;
  static const Duration period = Duration(days: 14);

  static const String dayKey = 'moodSupportDay';

  /// Low mood in the user's own words, in English and Dutch (Flemish too).
  /// Not "lie down", "low back pain" or the baby crying.
  static final RegExp lowMood = RegExp(
    r'\b(low mood|(my )?mood (is |s )?(still )?(a bit |quite |really |so |'
    r'very )?(low|down|rubbish|awful|flat)|feel(ing)? (so |really |quite |'
    r'a bit |very |pretty |rather )?(low|down|flat|empty|sad|hopeless|numb|'
    r'miserable)|'
    r'depress(ed|ion)|no motivation|can t be bothered with anything|'
    r'no joy|nothing makes me happy|'
    r'i (keep |ve been |have been )?(crying|cried)|in tears|'
    r'somber\w*|neerslachtig\w*|verdrietig|triestig|lusteloos|'
    r'(voel|voelde|voelt) (ik |je )?(me|mij) (\w+ ){0,3}(leeg|down|triest\w*|'
    r'somber|rot|ellendig|waardeloos|futloos|verdrietig)|'
    r'(humeur|stemming) (is )?(nog )?(steeds )?(wat |erg |heel |zo |echt )?'
    r'(laag|slecht|somber|down)|'
    r'nergens (meer )?zin in|geen zin (meer )?in (niks|niets|iets|het leven)|'
    r'zit niet lekker in (mijn|mn|m n) vel|'
    r'ik (moet |moest )?(huil|huilde|janken)|ik heb (zo |veel )?gehuild|'
    r'(zitten|zat|moest|moet) (te )?(wenen|huilen)|huilbui\w*|weende|'
    r'in tranen)\b',
  );

  /// It has gone on for weeks or months.
  static final RegExp weeks = RegExp(
    r'\b(for (a few |several |two |2 |three |3 |many |some )?(weeks|months)|'
    r'weeks now|months now|a couple of weeks|a fortnight|since (the )?'
    r'(summer|christmas|the birth|she was born|he was born)|'
    r'al (een paar |twee |2 |drie |3 |een hele tijd |zo lang )?(weken|maanden)|'
    r'al (een )?maand|sinds de (bevalling|geboorte|zomer|kerst)|'
    r'al heel lang|al lang)\b',
  );

  /// Said to have gone on for a few days: counts as several days.
  static final RegExp severalDays = RegExp(
    r'\b(for (a few|several|some|\d+|two|three|four|five) days|'
    r'a few days now|(a|the) last few days|al (een paar|enkele|meerdere|\d+|'
    r'twee|drie|vier|vijf) dagen|paar dagen al|de laatste dagen)\b',
  );

  /// How long was said, in any form ("since Monday", "3 days", "a week"):
  /// then the app doesn't ask.
  static final RegExp duration = RegExp(
    r'\b(since|sinds|for (a|one|two|three|\d+|a few|several|some) '
    r'(days?|weeks?|months?|years?)|\d+ (days?|weeks?|months?|dagen|weken|'
    r'maanden)|al (een|twee|drie|\d+|een paar|een hele) ?(dag|dagen|week|'
    r'weken|maand|maanden|jaar|tijd)|a week|a month|een week|een maand|'
    r'all week|hele week|weeks|weken|months|maanden|lately|laatste tijd|'
    r'tijdje)\b',
  );

  /// A new parent: the baby, feeds, the night feeds, maternity leave.
  static final RegExp parent = RegExp(
    r'\b(baby|newborn|my little one|the little one|breastfeed\w*|'
    r'night feeds?|feeding (her|him|the baby)|maternity leave|'
    r'paternity leave|de kleine|onze kleine|mijn kleine|kindje|'
    r'borstvoeding|aan de borst|flesje|flesjes|nachtvoeding|bevalling|'
    r'bevallen|kraam\w*|'
    r'zwangerschapsverlof|ouderschapsverlof|pasgeboren)\b',
  );

  static bool saysLowMood(String text) => lowMood.hasMatch(_normal(text));

  static bool saysWeeks(String text) => weeks.hasMatch(_normal(text));

  static bool saysDuration(String text) => duration.hasMatch(_normal(text));

  static bool aboutParent(String text) => parent.hasMatch(_normal(text));

  static String _normal(String text) =>
      TextUtils.normalize(text.replaceAll("'", ' ').replaceAll('’', ' '));

  /// The days (as "yyyy-mm-dd") on which [entries] (time, what was
  /// written) say low mood.
  static Set<String> daysIn(Iterable<(DateTime, String)> entries) => {
    for (final (at, text) in entries)
      if (saysLowMood(text))
        '${at.year}-${at.month.toString().padLeft(2, '0')}-'
            '${at.day.toString().padLeft(2, '0')}',
  };

  /// Which support line is due, if any: "weeks" when it has gone on for
  /// weeks, "days" when it was logged on [minDays] days or more in the last
  /// two weeks (or said to have gone on for a few days), else null. [now]
  /// is today's entry, [earlier] the other entries of the last two weeks.
  static String? due({
    required (DateTime, String) now,
    required Iterable<(DateTime, String)> earlier,
  }) {
    if (!saysLowMood(now.$2)) return null;
    final low = [
      now,
      for (final e in earlier)
        if (saysLowMood(e.$2)) e,
    ];
    if (low.any((e) => saysWeeks(e.$2))) return 'weeks';
    if (low.any((e) => severalDays.hasMatch(_normal(e.$2)))) return 'days';
    return daysIn(low).length >= minDays ? 'days' : null;
  }
}
