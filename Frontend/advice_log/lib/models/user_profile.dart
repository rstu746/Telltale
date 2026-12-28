import 'package:advice_log/models/ai_tone.dart';

/// Reasons a person may use the app (mirrors `reason_for_use` on the remote
/// backend user model).
enum UsageReason {
  trackSymptoms('track_symptoms'),
  chronicCondition('chronic_condition'),
  mentalWellbeing('mental_wellbeing'),
  doctorVisit('doctor_visit'),
  fitness('fitness');

  const UsageReason(this.id);
  final String id;

  String get labelKey => 'reason.$id';

  static UsageReason? fromId(String? id) {
    for (final reason in UsageReason.values) {
      if (reason.id == id) return reason;
    }
    return null;
  }
}

class UserProfile {
  final String name;
  final Set<UsageReason> reasons;
  final AiTone tone;
  final bool onboardingComplete;

  const UserProfile({
    this.name = '',
    this.reasons = const {},
    this.tone = AiTone.neutral,
    this.onboardingComplete = false,
  });

  UserProfile copyWith({
    String? name,
    Set<UsageReason>? reasons,
    AiTone? tone,
    bool? onboardingComplete,
  }) {
    return UserProfile(
      name: name ?? this.name,
      reasons: reasons ?? this.reasons,
      tone: tone ?? this.tone,
      onboardingComplete: onboardingComplete ?? this.onboardingComplete,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'reasons': reasons.map((r) => r.id).toList(),
    'tone': tone.id,
    'onboardingComplete': onboardingComplete,
  };

  factory UserProfile.fromJson(Map<dynamic, dynamic> json) {
    final rawReasons = (json['reasons'] as List?) ?? const [];
    return UserProfile(
      name: (json['name'] as String?) ?? '',
      reasons: rawReasons
          .map((r) => UsageReason.fromId(r as String?))
          .whereType<UsageReason>()
          .toSet(),
      tone: AiTone.fromId(json['tone'] as String?),
      onboardingComplete: (json['onboardingComplete'] as bool?) ?? false,
    );
  }
}
