part of 'onboarding_bloc.dart';

abstract class OnboardingEvent {}

class OnboardingStepChanged extends OnboardingEvent {
  final int step;

  OnboardingStepChanged(this.step);
}

class OnboardingDisclaimerAccepted extends OnboardingEvent {
  final bool accepted;

  OnboardingDisclaimerAccepted(this.accepted);
}

/// A "what to track" chip tapped.
class OnboardingFocusToggled extends OnboardingEvent {
  final String id;

  OnboardingFocusToggled(this.id);
}

/// The next appointment picked (null: none).
class OnboardingNextVisitChanged extends OnboardingEvent {
  final DateTime? day;

  OnboardingNextVisitChanged(this.day);
}

class OnboardingFirstEntryChanged extends OnboardingEvent {
  final String text;

  OnboardingFirstEntryChanged(this.text);
}

class CompleteOnboardingEvent extends OnboardingEvent {}
