import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/first_line.dart';
import 'package:advice_log/services/visits.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

part 'onboarding_event.dart';
part 'onboarding_state.dart';

/// Three screens: the promise, what to track, the first entry.
class OnboardingBloc extends Bloc<OnboardingEvent, OnboardingState> {
  final SettingsRepository _settingsRepository;

  /// Setting with what the user wants to keep track of (ids of
  /// [OnboardingState.focusOptions]); may be empty or "unsure".
  static const trackFocusKey = 'trackFocus';

  OnboardingBloc(this._settingsRepository)
    : super(OnboardingState(profile: _settingsRepository.getProfile())) {
    on<OnboardingStepChanged>(
      (event, emit) => emit(
        state.copyWith(
          step: event.step.clamp(0, OnboardingState.stepCount - 1),
        ),
      ),
    );
    on<OnboardingDisclaimerAccepted>(
      (event, emit) => emit(state.copyWith(disclaimerAccepted: event.accepted)),
    );
    on<OnboardingFocusToggled>((event, emit) {
      final focus = {...state.focus};
      if (!focus.remove(event.id)) {
        // "Not sure yet" and a choice exclude each other.
        if (event.id == OnboardingState.unsure) {
          focus.clear();
        } else {
          focus.remove(OnboardingState.unsure);
        }
        focus.add(event.id);
      }
      emit(state.copyWith(focus: focus));
    });
    on<OnboardingNextVisitChanged>(
      (event, emit) => emit(
        state.copyWith(nextVisit: event.day, clearNextVisit: event.day == null),
      ),
    );
    on<OnboardingFirstEntryChanged>(
      (event, emit) => emit(state.copyWith(firstEntry: event.text)),
    );
    on<CompleteOnboardingEvent>((event, emit) async {
      final profile = state.profile.copyWith(onboardingComplete: true);
      await Database.setSetting(trackFocusKey, state.focus.toList());
      if (state.nextVisit case final day?) await Visits.setNext(day);
      await FirstLine.keep(state.firstEntry);
      await _settingsRepository.saveProfile(profile);
      emit(state.copyWith(profile: profile, completed: true));
    });
  }
}
