part of 'report_bloc.dart';

abstract class ReportState {}

class ReportLoadingState extends ReportState {}

class ReportReadyState extends ReportState {
  final ReportOptions options;

  /// Selected preset in days (null = all, -1 = custom range).
  final int? presetDays;
  final List<Chat> entries;
  final List<HealthDomain> availableDomains;
  final String text;

  /// The readings of [text] as cells, for the PDF.
  final ReportTable? readingsTable;

  /// Every table of [text] (readings, own trackers), for the PDF.
  final List<ReportTable> tables;

  /// A report can be narrowed to some complaints (Plus).
  final bool canFocus;

  /// The saved focus reports ("For the physio").
  final List<ReportFocus> focuses;

  /// The complaints a focus can be made of.
  final List<FocusChoice> focusChoices;
  final bool hasModel;

  /// Device data was imported for this period (shows the toggle).
  final bool hasDeviceData;

  /// Summary of the whole period, by the app or the on-device AI.
  final String summary;
  final bool summaryByAi;
  final bool canAiSummary;
  final bool isWritingSummary;
  final bool summaryFailed;

  /// What the AI summary is written from, and which selection it is for.
  final String digest;
  final String selectionKey;
  final bool isGenerating;

  /// What to check before sharing, and what the user chose.
  final List<ReviewItem> review;
  final ReportChoices choices;

  /// A checked AI draft waiting for the user to read and edit it.
  final String? aiDraft;

  /// The last visit the default period starts from; null when none.
  final DateTime? lastVisit;

  /// The heading page 2 of the PDF starts with.
  final String pageTwoHeading;

  ReportReadyState({
    required this.options,
    required this.presetDays,
    required this.entries,
    required this.availableDomains,
    required this.text,
    this.readingsTable,
    this.tables = const [],
    this.canFocus = false,
    this.focuses = const [],
    this.focusChoices = const [],
    required this.hasModel,
    this.hasDeviceData = false,
    this.summary = '',
    this.summaryByAi = false,
    this.canAiSummary = false,
    this.isWritingSummary = false,
    this.summaryFailed = false,
    this.digest = '',
    this.selectionKey = '',
    this.isGenerating = false,
    this.review = const [],
    this.choices = const ReportChoices(),
    this.aiDraft,
    this.lastVisit,
    this.pageTwoHeading = '',
    this.figures = const [],
    this.figuresHeading = '',
  });

  /// The places marked on the body map, drawn in the PDF under
  /// [figuresHeading].
  final List<ReportFigure> figures;
  final String figuresHeading;

  /// Items not looked at yet: unsure entries and urgent advice the user
  /// has neither kept nor removed.
  int get toCheck => review
      .where(
        (r) =>
            r.kind != ReviewKind.ownWords &&
            !choices.kept.contains(r.chatId) &&
            !choices.removed.contains(r.chatId) &&
            !choices.alarmsRemoved.contains(r.chatId),
      )
      .length;

  int get missingSummaries => entries.where((e) => e.summary == null).length;
}
