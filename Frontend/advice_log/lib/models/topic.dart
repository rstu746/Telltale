import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/services/tag_labels.dart';

/// One topic of an entry: its category and a specific label, e.g.
/// (respiratory, "Common cold"). An entry can have several.
class Topic {
  const Topic(this.domain, this.tag);

  final HealthDomain domain;

  /// E.g. "Lower back pain"; may be empty when only the category is known.
  final String tag;

  /// The tag (as renamed, see [TagLabels.renamed]), or the category's name
  /// when there is no tag.
  String label(String Function(String key) translate) =>
      tag.trim().isNotEmpty && !_vague.contains(tag.trim().toLowerCase())
      ? TagLabels.renamed[tag] ?? tag
      : translate(domain.labelKey);

  /// Words that say something hurts but name nothing: "It hurts" is
  /// "Pain", never "Your hurts: where does it hurt?".
  static const _vague = {
    'hurts',
    'hurt',
    'it hurts',
    'hurting',
    'sore',
    'aching',
    'ache',
    'achy',
    'painful',
    'doet pijn',
    'doet zeer',
    'zeer',
    'pijnlijk',
  };

  @override
  bool operator ==(Object other) =>
      other is Topic &&
      other.domain == domain &&
      other.tag.toLowerCase() == tag.toLowerCase();

  @override
  int get hashCode => Object.hash(domain, tag.toLowerCase());

  @override
  String toString() => '${domain.id}/$tag';
}
