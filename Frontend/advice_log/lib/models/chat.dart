import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:hive/hive.dart';

part 'chat.g.dart';

/// A single health log entry. Each entry is a conversation with the assistant
/// plus the structured data extracted from it (domain, tag, severity...).
@HiveType(typeId: 0)
class Chat extends HiveObject {
  @HiveField(0)
  final String id;

  @HiveField(1)
  final String title;

  @HiveField(2)
  final DateTime createdAt;

  @HiveField(3)
  final bool visible;

  /// [HealthDomain.id] of the classification, null until classified.
  @HiveField(4)
  final String? domainId;

  /// Specific classification label, e.g. "Lower back pain".
  @HiveField(5)
  final String? tag;

  /// Whether the user confirmed (or corrected) the classification.
  @HiveField(6)
  final bool classificationConfirmed;

  /// The main complaint's severity, 0 to 10 (10 worst), as the user rated
  /// it or from the wording. Entries from before were 1–5 and are doubled
  /// once ([Database] migrates them).
  @HiveField(7)
  final int? severity;

  /// Short summary used in reports.
  @HiveField(8)
  final String? summary;

  @HiveField(9)
  final DateTime? updatedAt;

  @HiveField(10)
  final List<String> symptoms;

  /// Other topics of the entry besides the main one ([domainId] / [tag]),
  /// e.g. a cold that also spoils sleep. Same length as [otherTags].
  @HiveField(11)
  final List<String> otherDomainIds;

  @HiveField(12)
  final List<String> otherTags;

  /// The earlier entry this one continues ("ankle is way better today"),
  /// so the same episode isn't counted twice.
  @HiveField(13)
  final String? continuesId;

  /// Complaints the user linked to a long-term condition ("Back pain" is
  /// part of their POTS): complaint key (ComplaintCounts.keyOf) to the
  /// condition's name.
  @HiveField(14)
  final Map<String, String> conditionLinks;

  /// Complaints the app is not sure of ("Not sure: dizziness?"), as
  /// "domainId|tag". Shown dotted on the receipt and counted nowhere until
  /// the user taps one, which moves it to the topics.
  @HiveField(15)
  final List<String> guesses;

  /// Ratings the user set on the receipt, per complaint (keyOf, 0–10).
  /// They win over what the words say.
  @HiveField(16)
  final Map<String, int> ratings;

  Chat({
    required this.id,
    required this.title,
    required this.createdAt,
    this.visible = true,
    this.domainId,
    this.tag,
    this.classificationConfirmed = false,
    this.severity,
    this.summary,
    this.updatedAt,
    this.symptoms = const [],
    this.otherDomainIds = const [],
    this.otherTags = const [],
    this.continuesId,
    this.conditionLinks = const {},
    this.guesses = const [],
    this.ratings = const {},
  });

  /// [guesses] as topics.
  List<Topic> get guessTopics => [
    for (final g in guesses)
      Topic(
        HealthDomain.fromId(g.split('|').first),
        g.contains('|') ? g.substring(g.indexOf('|') + 1) : '',
      ),
  ];

  /// A topic as stored in [guesses].
  static String guessId(Topic t) => '${t.domain.id}|${t.tag}';

  bool get isContinuation => continuesId != null;

  bool get isClassified => domainId != null;

  /// Topics besides the main one.
  List<Topic> get otherTopics => [
    for (var i = 0; i < otherDomainIds.length; i++)
      Topic(
        HealthDomain.fromId(otherDomainIds[i]),
        i < otherTags.length ? otherTags[i] : '',
      ),
  ];

  /// Every topic, the main one first (empty until classified).
  List<Topic> get topics => [
    if (isClassified) Topic(domain, tag ?? ''),
    ...otherTopics,
  ];

  /// All categories of the entry, the main one first.
  List<HealthDomain> get domains => {for (final t in topics) t.domain}.toList();

  bool hasDomain(HealthDomain d) => domains.contains(d);

  HealthDomain get domain => HealthDomain.fromId(domainId);

  DateTime get lastActivity => updatedAt ?? createdAt;

  Chat copyWith({
    String? id,
    String? title,
    DateTime? createdAt,
    bool? visible,
    String? domainId,
    String? tag,
    bool? classificationConfirmed,
    int? severity,
    String? summary,
    DateTime? updatedAt,
    List<String>? symptoms,
    List<Topic>? otherTopics,
    String? continuesId,
    Map<String, String>? conditionLinks,
    List<Topic>? guessTopics,
    Map<String, int>? ratings,
    bool clearSummary = false,
  }) {
    return Chat(
      id: id ?? this.id,
      title: title ?? this.title,
      createdAt: createdAt ?? this.createdAt,
      visible: visible ?? this.visible,
      domainId: domainId ?? this.domainId,
      tag: tag ?? this.tag,
      classificationConfirmed:
          classificationConfirmed ?? this.classificationConfirmed,
      severity: severity ?? this.severity,
      summary: clearSummary ? null : (summary ?? this.summary),
      updatedAt: updatedAt ?? this.updatedAt,
      symptoms: symptoms ?? this.symptoms,
      otherDomainIds: otherTopics == null
          ? otherDomainIds
          : [for (final t in otherTopics) t.domain.id],
      otherTags: otherTopics == null
          ? otherTags
          : [for (final t in otherTopics) t.tag],
      continuesId: continuesId ?? this.continuesId,
      conditionLinks: conditionLinks ?? this.conditionLinks,
      guesses: guessTopics == null
          ? guesses
          : [for (final t in guessTopics) guessId(t)],
      ratings: ratings ?? this.ratings,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'createdAt': createdAt.toIso8601String(),
      'visible': visible,
      'domainId': domainId,
      'tag': tag,
      'classificationConfirmed': classificationConfirmed,
      'severity': severity,
      'summary': summary,
      'updatedAt': updatedAt?.toIso8601String(),
      'symptoms': symptoms,
      'continuesId': continuesId,
      if (conditionLinks.isNotEmpty) 'conditionLinks': conditionLinks,
      if (guesses.isNotEmpty) 'guesses': guesses,
      if (ratings.isNotEmpty) 'ratings': ratings,
      'otherTopics': [
        for (final t in otherTopics) {'domainId': t.domain.id, 'tag': t.tag},
      ],
    };
  }

  factory Chat.fromJson(Map<String, dynamic> json) {
    return Chat(
      id: json['id'],
      title: json['title'],
      createdAt: DateTime.parse(json['createdAt']),
      visible: json['visible'] ?? true,
      domainId: json['domainId'],
      tag: json['tag'],
      classificationConfirmed: json['classificationConfirmed'] ?? false,
      severity: json['severity'],
      summary: json['summary'],
      updatedAt: json['updatedAt'] == null
          ? null
          : DateTime.parse(json['updatedAt']),
      symptoms: List<String>.from(json['symptoms'] ?? const []),
      continuesId: json['continuesId'] as String?,
      conditionLinks: {
        for (final e in ((json['conditionLinks'] as Map?) ?? const {}).entries)
          '${e.key}': '${e.value}',
      },
      guesses: [for (final g in (json['guesses'] as List? ?? const [])) '$g'],
      ratings: {
        for (final e in ((json['ratings'] as Map?) ?? const {}).entries)
          if (e.value is num) '${e.key}': (e.value as num).toInt(),
      },
      otherDomainIds: [
        for (final t in (json['otherTopics'] as List? ?? const []))
          '${(t as Map)['domainId']}',
      ],
      otherTags: [
        for (final t in (json['otherTopics'] as List? ?? const []))
          '${(t as Map)['tag'] ?? ''}',
      ],
    );
  }
}
