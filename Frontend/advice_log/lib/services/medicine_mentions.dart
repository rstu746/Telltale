import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:clock/clock.dart';

/// Medicines the user wrote about in their entries but has not added
/// ("Ik slik metformine 2x 500 mg", "I'm on acenocoumarol"): the app
/// offers to add each one once, and never again after "Add" or "No
/// thanks". Only names the app knows are offered; nothing is looked up.
class MedicineMentions {
  MedicineMentions._();

  /// Names already offered (added or declined), normalized.
  static const String doneKey = 'medicineOffersDone';

  /// Entries this many days back are read.
  static const int days = 30;

  /// Common medicine names (generic and a few brands), English and Dutch
  /// spellings; the user's own spelling is what is offered.
  static final RegExp _known = RegExp(
    r'\b(paracetamol|acetaminophen|ibuprofen|nurofen|advil|brufen|naproxen|'
    r'aleve|diclofenac|voltaren|aspirine?|ascal|acenocoumarol|sintrom|'
    r'fenprocoumon|marcoumar|warfarine?|apixaban|eliquis|rivaroxaban|'
    r'xarelto|dabigatran|clopidogrel|metformine?|insuline?|gliclazide?|'
    r'amlodipine?|lisinopril|ramipril|enalapril|losartan|metoprolol|'
    r'bisoprolol|atenolol|propranolol|hydrochloo?rthiazide?|furosemide?|'
    r'simvastatine?|atorvastatine?|rosuvastatine?|omeprazole?|'
    r'pantoprazole?|esomeprazole?|levothyroxine?|salbutamol|ventolin|'
    r'budesonide?|fluticason|fluticasone|beclometason|beclometasone|'
    r'montelukast|cetirizine?|loratadine?|fexofenadine?|desloratadine?|'
    r'sertraline?|citalopram|escitalopram|fluoxetine?|paroxetine?|'
    r'venlafaxine?|mirtazapine?|amitriptyline?|sumatriptan|rizatriptan|'
    r'codeine?|tramadol|oxycodone?|prednisolone?|prednisone?|buscopan|'
    r'butylscopolamine?|loperamide?|imodium|mebeverine?|macrogol|'
    r'movicolon|lactulose|gaviscon|melatonine?|temazepam|oxazepam|'
    r'diazepam|lorazepam|amoxicilline?|doxycycline?|nitrofurantoine?)\b',
    caseSensitive: false,
  );

  static final RegExp _not = RegExp(
    r"\b(no|not|don't|dont|didn't|didnt|haven't|havent|never|stopped|without|geen|niet|nooit|zonder|"
    r'gestopt)\s+(\w+\s+){0,2}$',
    caseSensitive: false,
  );

  /// Whether [text] names a medicine the app knows.
  static bool names(String text) => _known.hasMatch(text);

  /// The medicines named in [text], in the user's spelling ("Metformine"),
  /// each once; not where the user says they don't take it.
  static List<String> inText(String text) {
    final out = <String>[];
    for (final m in _known.allMatches(text)) {
      final before = text.substring(0, m.start);
      final clause = before.split(RegExp(r'[.!?,;\n]')).last;
      if (_not.hasMatch(clause)) continue;
      final word = m.group(0)!;
      final name = word[0].toUpperCase() + word.substring(1).toLowerCase();
      if (!out.any((o) => _same(o, name))) out.add(name);
    }
    return out;
  }

  /// The medicines [text] says were taken ("took 2 ibuprofen", "the
  /// paracetamol isn't doing much"): [inText] without the questions
  /// ("can I take ibuprofen with my blood pressure tablets?") and without
  /// "no ibuprofen".
  static List<String> takenIn(String text) {
    final out = <String>[];
    for (final s in text.split(RegExp(r'(?<=[.!?])\s+|[\n\u2029]+'))) {
      if (AnswerLibrary.isQuestion(s)) continue;
      for (final m in _known.allMatches(s)) {
        // "The question about ibuprofen" names it without taking it.
        final clause = s.substring(0, m.start).split(RegExp(r'[,;]')).last;
        if (_about.hasMatch(clause) || _not.hasMatch(clause)) continue;
        final word = m.group(0)!;
        final name = word[0].toUpperCase() + word.substring(1).toLowerCase();
        if (!out.any((o) => same(o, name))) out.add(name);
      }
    }
    return out;
  }

  static final RegExp _about = RegExp(
    r'\b(about|regarding|over|question|vraag|vragen)\s+(\w+\s+){0,2}$',
    caseSensitive: false,
  );

  /// "Metformin" and "Metformine" are the same medicine.
  static bool same(String a, String b) => _same(a, b);

  static String _key(String name) =>
      TextUtils.normalize(name).replaceFirst(RegExp(r'e$'), '');

  /// "Metformin" and "Metformine" are the same medicine.
  static bool _same(String a, String b) {
    final x = _key(a), y = _key(b);
    return x == y || x.startsWith(y) || y.startsWith(x);
  }

  /// The medicines in [texts] that are not in [have] and not offered
  /// before ([done]), in the order they were first written.
  static List<String> offers({
    required Iterable<String> texts,
    required List<Medicine> have,
    Set<String> done = const {},
  }) {
    final out = <String>[];
    for (final text in texts) {
      for (final name in inText(text)) {
        if (out.any((o) => _same(o, name))) continue;
        if (have.any(
          (m) => TextUtils.normalize(
            m.name,
          ).split(' ').any((w) => w.length > 3 && _same(w, name)),
        )) {
          continue;
        }
        if (done.any((d) => _same(d, name))) continue;
        out.add(name);
      }
    }
    return out;
  }

  /// Names already offered.
  static Set<String> get done => {
    for (final n in Database.getSetting<List>(doneKey) ?? const [])
      if (n is String) n,
  };

  /// Never offers [name] again (added, or "No thanks").
  static Future<void> markDone(String name) =>
      Database.setSetting(doneKey, {...done, _key(name)}.toList());

  /// The next medicine to offer from the user's own entries of the last
  /// [days] days, or null.
  static String? next(List<Medicine> have) {
    final now = clock.now();
    final from = DateTime(now.year, now.month, now.day - (days - 1));
    final chats = [
      for (final c in Database.getAllChats())
        if (!c.createdAt.isBefore(from) &&
            !ComplaintCounts.isAboutSomeoneElse(c))
          c,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final texts = [
      for (final c in chats)
        PeriodFacts.ownMessages(
          Database.getMessagesForChat(c.id),
        ).map((m) => m.content).join('\n'),
    ];
    return offers(texts: texts, have: have, done: done).firstOrNull;
  }
}
