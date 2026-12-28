/// How a medicine is taken.
enum MedicineKind {
  /// At set times every day ("amlodipine 5 mg at 8:00").
  scheduled,

  /// When needed ("paracetamol 500 mg").
  asNeeded;

  static MedicineKind fromId(String? id) =>
      id == 'asNeeded' ? MedicineKind.asNeeded : MedicineKind.scheduled;
}

/// A medicine the user takes, as they name it. Nothing is looked up; the
/// app only recognises a few names to count doses safely (paracetamol,
/// ibuprofen) and to note things to watch (a blood thinner).
class Medicine {
  const Medicine({
    required this.id,
    required this.name,
    this.dose = '',
    this.kind = MedicineKind.scheduled,
    this.times = const [],
    this.reminders = false,
    this.reason = '',
    required this.added,
    this.stopped,
  });

  final String id;
  final String name;

  /// As the user writes it: "500 mg", "1 tablet", "2 puffs".
  final String dose;
  final MedicineKind kind;

  /// For [MedicineKind.scheduled]: "08:00", "20:00", in order.
  final List<String> times;

  /// A phone reminder at each of [times] (a generic text, never the name).
  final bool reminders;

  /// What it is for, in the user's words.
  final String reason;
  final DateTime added;

  /// When the user stopped taking it; kept for the report and history.
  final DateTime? stopped;

  bool get isActive => stopped == null;

  /// "Amlodipine 5 mg".
  String get label => dose.trim().isEmpty ? name : '$name ${dose.trim()}';

  Medicine copyWith({
    String? name,
    String? dose,
    MedicineKind? kind,
    List<String>? times,
    bool? reminders,
    String? reason,
    DateTime? Function()? stopped,
  }) => Medicine(
    id: id,
    name: name ?? this.name,
    dose: dose ?? this.dose,
    kind: kind ?? this.kind,
    times: times ?? this.times,
    reminders: reminders ?? this.reminders,
    reason: reason ?? this.reason,
    added: added,
    stopped: stopped == null ? this.stopped : stopped(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'dose': dose,
    'kind': kind.name,
    'times': times,
    'reminders': reminders,
    'reason': reason,
    'added': added.toIso8601String(),
    if (stopped != null) 'stopped': stopped!.toIso8601String(),
  };

  static Medicine? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], name = json['name'];
    final added = DateTime.tryParse('${json['added']}');
    if (id is! String || name is! String || added == null) return null;
    return Medicine(
      id: id,
      name: name,
      dose: json['dose'] as String? ?? '',
      kind: MedicineKind.fromId(json['kind'] as String?),
      times: [
        for (final t in json['times'] as List? ?? const [])
          if (t is String) t,
      ],
      reminders: json['reminders'] == true,
      reason: json['reason'] as String? ?? '',
      added: added,
      stopped: DateTime.tryParse('${json['stopped']}'),
    );
  }
}

/// One dose taken.
class Dose {
  const Dose({
    required this.id,
    required this.medicineId,
    required this.at,
    this.slot,
  });

  final String id;
  final String medicineId;
  final DateTime at;

  /// The planned time it was for ("08:00"), or null when taken as needed.
  final String? slot;

  Map<String, dynamic> toJson() => {
    'id': id,
    'm': medicineId,
    'at': at.toIso8601String(),
    if (slot != null) 'slot': slot,
  };

  static Dose? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], m = json['m'];
    final at = DateTime.tryParse('${json['at']}');
    if (id is! String || m is! String || at == null) return null;
    return Dose(id: id, medicineId: m, at: at, slot: json['slot'] as String?);
  }
}
