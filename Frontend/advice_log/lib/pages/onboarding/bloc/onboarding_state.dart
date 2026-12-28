part of 'onboarding_bloc.dart';

class OnboardingState {
  static const int stepCount = 4;

  /// "Not sure yet": nothing in particular.
  static const unsure = 'unsure';

  /// What the user can say they want to keep track of.
  static const focusOptions = [
    'headache',
    'cycle',
    'gut',
    'blood_pressure',
    'diabetes',
    'fatigue',
    'joints',
    'mood_sleep',
    unsure,
  ];

  final int step;
  final bool disclaimerAccepted;
  final UserProfile profile;
  final Set<String> focus;
  final DateTime? nextVisit;
  final String firstEntry;
  final bool completed;

  const OnboardingState({
    this.step = 0,
    this.disclaimerAccepted = false,
    this.profile = const UserProfile(),
    this.focus = const {},
    this.nextVisit,
    this.firstEntry = '',
    this.completed = false,
  });

  bool get canContinue => switch (step) {
    0 => disclaimerAccepted,
    _ => true,
  };
  bool get isLastStep => step == stepCount - 1;

  OnboardingState copyWith({
    int? step,
    bool? disclaimerAccepted,
    UserProfile? profile,
    Set<String>? focus,
    DateTime? nextVisit,
    bool clearNextVisit = false,
    String? firstEntry,
    bool? completed,
  }) {
    return OnboardingState(
      step: step ?? this.step,
      disclaimerAccepted: disclaimerAccepted ?? this.disclaimerAccepted,
      profile: profile ?? this.profile,
      focus: focus ?? this.focus,
      nextVisit: clearNextVisit ? null : nextVisit ?? this.nextVisit,
      firstEntry: firstEntry ?? this.firstEntry,
      completed: completed ?? this.completed,
    );
  }
}
