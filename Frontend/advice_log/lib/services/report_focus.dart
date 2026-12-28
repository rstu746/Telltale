import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:clock/clock.dart';

/// A complaint the report can be narrowed to, with how many entries it
/// came up in.
class FocusChoice {
  const FocusChoice(this.key, this.name, this.count);

  /// [ComplaintCounts.keyOf]: "body:back", "headache".
  final String key;
  final String name;
  final int count;
}

/// A report narrowed to some complaints, with a name ("For the physio"):
/// only the entries about them, and the counts, patterns, readings,
/// medicines and appointment points that go with them.
class ReportFocus {
  const ReportFocus({
    required this.id,
    required this.name,
    required this.keys,
    required this.labels,
  });

  final String id;
  final String name;

  /// The complaints, as [ComplaintCounts.keyOf] keys.
  final List<String> keys;

  /// Their names when the focus was saved, in the same order.
  final List<String> labels;

  ReportFocus copyWith({
    String? name,
    List<String>? keys,
    List<String>? labels,
  }) => ReportFocus(
    id: id,
    name: name ?? this.name,
    keys: keys ?? this.keys,
    labels: labels ?? this.labels,
  );

  /// Whether entry [c] is about one of the complaints.
  bool coversEntry(Chat c) => c.topics.any(
    (t) =>
        ComplaintCounts.isComplaint(t) &&
        keys.contains(ComplaintCounts.keyOf(t)),
  );

  bool _names(String text) {
    final t = TextUtils.normalize(text);
    return labels.any((l) {
      final n = TextUtils.normalize(l);
      return n.isNotEmpty && t.contains(n);
    });
  }

  static final LocalClassifier _classifier = LocalClassifier();

  /// The complaint a medicine is for, read from what the user wrote as its
  /// reason ("back pain" -> "body:back"); null when it names none.
  static String? complaintOf(Medicine m) {
    if (m.reason.trim().isEmpty) return null;
    final c = _classifier.classify(m.reason);
    if (c.domain == HealthDomain.general) return null;
    final topic = Topic(c.domain, c.tag);
    if (!ComplaintCounts.isComplaint(topic)) return null;
    return ComplaintCounts.keyOf(topic);
  }

  /// Medicines stay, unless their reason links them to another complaint.
  /// Returns those kept and how many were left out.
  ({List<MedicineUse> kept, int leftOut}) medicines(List<MedicineUse> all) {
    final kept = [
      for (final u in all)
        if (complaintOf(u.medicine) case final key
            when key == null || keys.contains(key) || _names(u.medicine.reason))
          u,
    ];
    return (kept: kept, leftOut: all.length - kept.length);
  }

  /// The appointment points that go with the complaints: the user's own
  /// points and questions stay; urgent advice and complaints only when
  /// they name one of them; readings only when the report has readings;
  /// medicines only when the medicine is in the report.
  List<PrepPoint> points(
    List<PrepPoint> all, {
    required List<Medicine> medicines,
    required bool hasReadings,
  }) => [
    for (final p in all)
      if (switch (p.kind) {
        PrepKind.own || PrepKind.question => true,
        PrepKind.alarm || PrepKind.complaint => _names(p.text),
        PrepKind.reading => hasReadings,
        PrepKind.medicine => medicines.any(
          (m) => p.text.toLowerCase().contains(m.label.toLowerCase()),
        ),
      })
        p,
  ];

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'keys': keys,
    'labels': labels,
  };

  static ReportFocus? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], name = json['name'];
    final keys = json['keys'], labels = json['labels'];
    if (id is! String || name is! String || keys is! List) return null;
    final k = [for (final x in keys) '$x'];
    final l = [for (final x in labels is List ? labels : const []) '$x'];
    if (k.isEmpty) return null;
    return ReportFocus(
      id: id,
      name: name,
      keys: k,
      labels: [for (var i = 0; i < k.length; i++) i < l.length ? l[i] : k[i]],
    );
  }
}

/// The saved focus reports, on the phone (encrypted settings, in the
/// backup, gone with "delete my health data").
class ReportFocuses {
  ReportFocuses._();

  static const String key = 'reportFocuses';

  static List<ReportFocus> all() => [
    for (final j in Database.getSetting<List>(key) ?? const [])
      ?ReportFocus.fromJson(j),
  ];

  static Future<void> _write(List<ReportFocus> list) =>
      Database.setSetting(key, [for (final f in list) f.toJson()]);

  /// Adds [f] or replaces the one with its id.
  static Future<void> save(ReportFocus f) async {
    final list = all();
    final i = list.indexWhere((x) => x.id == f.id);
    if (i == -1) {
      list.add(f);
    } else {
      list[i] = f;
    }
    await _write(list);
  }

  static Future<void> delete(String id) => _write([
    for (final f in all())
      if (f.id != id) f,
  ]);

  static int _seq = 0;
  static String newId() => '${clock.now().microsecondsSinceEpoch}-${_seq++}';

  /// The complaints in [chats] to choose from, most entries first: each
  /// once, by [ComplaintCounts.keyOf] (also when part of a condition or
  /// urgent), with the name used most for it. Exercise, a crisis and
  /// context like food are not offered.
  static List<FocusChoice> choices(
    Iterable<Chat> chats, {
    required String Function(Topic) label,
    String Function(String key)? translate,
  }) {
    final counts = <String, int>{};
    final names = <String, Map<String, int>>{};
    for (final c in chats) {
      final seen = <String>{};
      for (final t in c.topics) {
        if (!ComplaintCounts.isComplaint(t)) continue;
        final k = ComplaintCounts.keyOf(t);
        if (k == 'crisis') continue;
        final n = names[k] ??= {};
        n[label(t)] = (n[label(t)] ?? 0) + 1;
        if (seen.add(k)) counts[k] = (counts[k] ?? 0) + 1;
      }
    }
    String best(String k) {
      final n = names[k]!;
      final most =
          (n.keys.toList()..sort((a, b) {
                final byCount = n[b]!.compareTo(n[a]!);
                return byCount != 0 ? byCount : a.compareTo(b);
              }))
              .first;
      return translate == null
          ? most
          : ComplaintCounts.nameFor(k, most, translate) ?? most;
    }

    final keys = counts.keys.toList()
      ..sort((a, b) {
        final byCount = counts[b]!.compareTo(counts[a]!);
        return byCount != 0 ? byCount : best(a).compareTo(best(b));
      });
    return [for (final k in keys) FocusChoice(k, best(k), counts[k]!)];
  }
}
