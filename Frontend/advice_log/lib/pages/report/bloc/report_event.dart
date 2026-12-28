part of 'report_bloc.dart';

abstract class ReportEvent {}

class InitReportEvent extends ReportEvent {
  final String locale;

  InitReportEvent({required this.locale});
}

/// Preset period in days; null means all entries.
class SetReportPeriodEvent extends ReportEvent {
  final int? days;

  SetReportPeriodEvent(this.days);
}

class SetReportRangeEvent extends ReportEvent {
  final DateTime from;
  final DateTime to;

  SetReportRangeEvent(this.from, this.to);
}

class ToggleReportDomainEvent extends ReportEvent {
  final HealthDomain domain;

  ToggleReportDomainEvent(this.domain);
}

class ToggleReportDeviceDataEvent extends ReportEvent {}

class ToggleReportCheckInsEvent extends ReportEvent {}

/// Let the on-device AI write the whole-period summary.
class WriteAiSummaryEvent extends ReportEvent {
  final String languageCode;

  WriteAiSummaryEvent(this.languageCode);
}

/// Go back to the summary the app writes itself.
class UseLocalSummaryEvent extends ReportEvent {}

/// Generate missing AI summaries for the selected entries.
class GenerateReportSummariesEvent extends ReportEvent {
  final String languageCode;

  GenerateReportSummariesEvent(this.languageCode);
}

/// Builds the report again (Plus was turned on).
class RefreshReportEvent extends ReportEvent {}

/// Narrows the report to the complaints of [focus]; null: the full report.
class SetReportFocusEvent extends ReportEvent {
  final ReportFocus? focus;

  SetReportFocusEvent(this.focus);
}

/// Saves a new or changed focus report and shows it.
class SaveReportFocusEvent extends ReportEvent {
  final ReportFocus focus;

  SaveReportFocusEvent(this.focus);
}

class DeleteReportFocusEvent extends ReportEvent {
  final String id;

  DeleteReportFocusEvent(this.id);
}

/// Leaves an entry out of the report, or puts it back; the journal keeps
/// it either way.
class SetReportRemovedEvent extends ReportEvent {
  final String chatId;
  final bool removed;

  SetReportRemovedEvent(this.chatId, {required this.removed});
}

/// Leaves an entry's urgent advice out of the report, or puts it back.
class SetReportAlarmRemovedEvent extends ReportEvent {
  final String chatId;
  final bool removed;

  SetReportAlarmRemovedEvent(this.chatId, {required this.removed});
}

/// Quotes an entry in the patient's own words on page 2 (opt-in).
class SetReportOwnWordsEvent extends ReportEvent {
  final String chatId;
  final bool on;

  SetReportOwnWordsEvent(this.chatId, {required this.on});
}

/// The user read and edited the checked AI draft: it is the summary now.
class UseAiDraftEvent extends ReportEvent {
  final String text;

  UseAiDraftEvent(this.text);
}
