import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:advice_log/pages/plus/plus_page.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/pages/chat/widgets/classification_card.dart';
import 'package:advice_log/pages/chat/widgets/clarify_card.dart';
import 'package:advice_log/pages/chat/widgets/complaint_editor.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/pages/chat/widgets/entry_details_sheet.dart';
import 'package:advice_log/pages/chat/widgets/entry_edit_sheet.dart';
import 'package:advice_log/pages/chat/widgets/piece_editor.dart';
import 'package:advice_log/services/entry_pieces.dart';
import 'package:advice_log/services/piece_edits.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/pages/chat/widgets/message_bubble.dart';
import 'package:advice_log/pages/chat/widgets/receipt_card.dart';
import 'package:advice_log/pages/chat/widgets/saved_entry_view.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/services/entry_receipt.dart';
import 'package:advice_log/pages/chat/widgets/related_entries_card.dart';
import 'package:advice_log/services/access.dart';
import 'package:advice_log/services/entry_settling.dart';
import 'package:advice_log/services/reply_view.dart';
import 'package:advice_log/services/first_line.dart';
import 'package:clock/clock.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/understanding/understanding_model_service.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/services/speech_input.dart';
import 'package:advice_log/widgets/domain_badge.dart';
import 'package:advice_log/widgets/safety_banner.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:advice_log/widgets/spotted_patterns.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'bloc/chat_bloc.dart';
import '../../service_locator.dart';
import '../challenges/challenge_widgets.dart';
import '../../repositories/chat_repository.dart';
import '../../theme.dart';

class ChatPageArgs {
  final String? chatId;

  /// Text to pre-fill the input with (e.g. from a suggestion chip).
  final String? draft;

  /// Saved from the Write sheet: [draft] is sent at once, dated [at] when
  /// it is about an earlier day.
  final bool send;
  final DateTime? at;

  /// What was tapped on the Write sheet for the day ([QuickThings] choice
  /// ids), kept with the new entry.
  final List<String> things;

  /// What was tapped on the Write sheet as pieces of the entry.
  final EntryDraft pieces;

  /// [draft] is the line from onboarding ([FirstLine]): saved by itself as
  /// soon as the trial or a plan is active, and never lost before that.
  final bool firstLine;

  const ChatPageArgs({
    this.chatId,
    this.draft,
    this.send = false,
    this.at,
    this.things = const [],
    this.pieces = const EntryDraft([]),
    this.firstLine = false,
  });
}

enum _MenuAction { edit, details, summarize, delete }

class ChatPage extends StatefulWidget {
  final String? chatId;
  final String? draft;

  /// Send [draft] as soon as the page is ready (from the Write sheet).
  final bool send;
  final DateTime? at;

  /// Tapped on the Write sheet: kept with the entry [draft] makes.
  final List<String> things;

  /// Tapped on the Write sheet as pieces: saved with the words.
  final EntryDraft pieces;

  /// See [ChatPageArgs.firstLine].
  final bool firstLine;

  const ChatPage({
    super.key,
    this.chatId,
    this.draft,
    this.send = false,
    this.at,
    this.things = const [],
    this.pieces = const EntryDraft([]),
    this.firstLine = false,
  });

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  late final TextEditingController _messageController = TextEditingController(
    text: _autoSend ? '' : widget.draft ?? '',
  );

  /// The Write sheet's words, still to send once the page is ready.
  late bool _autoSend = widget.send && (widget.draft ?? '').trim().isNotEmpty;

  /// An entry opened again, not one being written: it starts at the top
  /// with the user's own words.
  bool get _viewing => widget.chatId != null;

  final ScrollController _scroll = ScrollController();

  /// Something was added below: shown, and the reply to it too.
  bool _toEnd = false;

  void _showEnd(ChatState state) {
    if (!_viewing) return;
    if (state.pendingMessage != null) _toEnd = true;
    if (!_toEnd) return;
    if (!state.isLoading) _toEnd = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  ChatBloc? _bloc;
  PlusService? _plus;

  /// The line from onboarding could not be saved without the trial. Saves it
  /// once that is active and this page is in front, unless the user is
  /// changing it: then they send it.
  void _sendFirstLine() {
    final bloc = _bloc;
    final line = _messageController.text.trim();
    if (!mounted || bloc == null || !bloc.state.needsPlan || !Access.has) {
      return;
    }
    if (FirstLine.claimed) return;
    if (line.isEmpty || line != widget.draft?.trim()) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    _sendTo(bloc);
  }

  /// Each change is kept at once: whoever saves the line after this page
  /// closes has it as it is now. Not while it is being sent (the field is
  /// empty then), or once it is an entry.
  void _keepFirstLine() {
    if (_autoSend || FirstLine.claimed || _bloc?.state.chat != null) return;
    unawaited(FirstLine.keep(_messageController.text));
  }

  /// Sent from here and not shown yet: when the entry names a body part,
  /// the map opens by itself to say where, without tapping "Where?".
  bool _mapAfterSend = false;

  /// The map question open before sending: not opened again by itself.
  String? _mapBefore;

  static String? _mapId(EntryPiece? p) =>
      p == null ? null : '${p.ask?.key}/${p.question}';

  void _expectMap() {
    _mapAfterSend = true;
    _mapBefore = _mapId(_bloc?.state.pieces?.mapAsk);
  }

  void _openMapOnce(BuildContext context, ChatState state) {
    if (!_mapAfterSend || state is! ExistingChatState || state.isLoading) {
      return;
    }
    _mapAfterSend = false;
    if (state.errorKey != null || state.needsPlan) return;
    final piece = state.pieces?.mapAsk;
    if (piece == null || _mapId(piece) == _mapBefore) return;
    // Not over a reply that says where to get support or help.
    final reply = state.chat?.messages.where((m) => !m.isByUser).lastOrNull;
    if (reply != null && _replyView.hasAdvice(reply.content)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && context.mounted) _editPiece(context, piece: piece);
    });
  }

  /// Speaking instead of typing: only where the phone recognises the
  /// language itself (null while checking).
  bool? _canSpeak;
  bool _listening = false;

  /// What was in the field before speaking: spoken words are added to it.
  String _before = '';

  /// Sent while still listening: late words must not refill the field.
  bool _sentWhileListening = false;

  @override
  void initState() {
    super.initState();
    // Load the on-device model while they type.
    getIt<OnDeviceModelService>().warmUp();
    getIt<UnderstandingModelService>().warmUp();
    if (widget.firstLine) {
      _messageController.addListener(_keepFirstLine);
      if (getIt.isRegistered<PlusService>()) {
        _plus = getIt<PlusService>()..addListener(_sendFirstLine);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.firstLine) {
      // Also when a page on top (the plans) closes.
      ModalRoute.of(context);
      WidgetsBinding.instance.addPostFrameCallback((_) => _sendFirstLine());
    }
    if (_canSpeak == null && getIt.isRegistered<SpeechInput>()) {
      getIt<SpeechInput>().available(_speechLocale).then((ok) {
        if (mounted) setState(() => _canSpeak = ok);
      });
    }
  }

  String get _speechLocale =>
      context.locale.languageCode == 'nl' ? 'nl_NL' : 'en_GB';

  @override
  void dispose() {
    // An undo belongs to this entry: it goes with it.
    if (_undoShown) {
      final messenger = _undoMessenger;
      // Not while the tree is being taken down.
      Future.microtask(() {
        if (messenger != null && messenger.mounted) {
          messenger.hideCurrentSnackBar();
        }
      });
    }
    if (_listening) getIt<SpeechInput>().stop();
    _plus?.removeListener(_sendFirstLine);
    // Closed before it was sent: it still waits.
    if (widget.firstLine && _autoSend) FirstLine.release();
    _messageController.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Set when the user taps stop (or sends): the recognizer stopping by
  /// itself after a pause is not the end of the entry.
  bool _stopAsked = false;
  DateTime? _listenStarted;

  /// How long one spoken entry may run in total, across restarts.
  static const Duration _maxListening = Duration(minutes: 5);

  Future<void> _toggleSpeech() async {
    final speech = getIt<SpeechInput>();
    if (_listening) {
      _stopAsked = true;
      await speech.stop();
      return;
    }
    _stopAsked = false;
    _sentWhileListening = false;
    _listenStarted = DateTime.now();
    setState(() => _listening = true);
    await _listen(speech);
  }

  /// Starts (or, after the recognizer stopped by itself, continues)
  /// listening; the words are added after what is in the field.
  Future<void> _listen(SpeechInput speech, {bool again = false}) async {
    final text = _messageController.text.trimRight();
    _before = text.isEmpty ? '' : '$text ';
    final started = await speech.start(
      _speechLocale,
      onWords: (words, _) {
        if (!mounted || _sentWhileListening) return;
        final t = '$_before$words';
        _messageController.value = TextEditingValue(
          text: t,
          selection: TextSelection.collapsed(offset: t.length),
        );
      },
      onStopped: () {
        if (!mounted) return;
        final started = _listenStarted;
        final keepGoing =
            !_stopAsked &&
            !_sentWhileListening &&
            started != null &&
            DateTime.now().difference(started) < _maxListening;
        if (!keepGoing) {
          setState(() => _listening = false);
          return;
        }
        // A pause, or the recognizer's own time limit: carry on, so a
        // longer story is not cut off halfway.
        Future<void>.delayed(const Duration(milliseconds: 400), () {
          if (mounted && _listening && !_stopAsked && !_sentWhileListening) {
            _listen(speech, again: true);
          }
        });
      },
    );
    if (!started && mounted) {
      setState(() => _listening = false);
      if (!again) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('chat.speech_failed'.tr())));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) =>
          _bloc = ChatBloc(getIt<ChatRepository>())
            ..add(InitialChatEvent(chatId: widget.chatId)),
      child: BlocConsumer<ChatBloc, ChatState>(
        listener: (context, state) {
          if (_autoSend && state is NewChatState) {
            _autoSend = false;
            _expectMap();
            context.read<ChatBloc>().add(
              SendMessageEvent(
                message: widget.draft!.trim(),
                languageCode: context.locale.languageCode,
                at: widget.at,
                things: widget.things,
                draft: widget.pieces,
                firstLine: widget.firstLine,
              ),
            );
            return;
          }
          _openMapOnce(context, state);
          _showEnd(state);
          if (state is ChatDeletedState) {
            Navigator.of(context).pop();
          } else if (state.needsPlan) {
            // Nothing was stored: the words go back in the field.
            if (state.unsentText case final text?
                when _messageController.text.trim().isEmpty) {
              _messageController.text = text;
            }
            // The trial may have started in the meantime.
            if (widget.firstLine) _sendFirstLine();
          } else if (state.errorKey != null) {
            // Nothing was stored: the words go back in the field.
            if (state.unsentText case final text?
                when _messageController.text.trim().isEmpty) {
              _messageController.text = text;
            }
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(state.errorKey!.tr())));
          }
        },
        builder: (context, state) {
          final chat = state.chat?.chat;
          // Close the keyboard when leaving (back button or swipe), so it
          // doesn't stay up over the previous screen.
          return PopScope(
            onPopInvokedWithResult: (_, _) =>
                FocusManager.instance.primaryFocus?.unfocus(),
            child: Scaffold(
              appBar: _buildAppBar(context, state, chat),
              body: Column(
                children: [
                  SafetyBanner(
                    level: state.safety,
                    onDismiss: state.chat == null || state.isLoading
                        ? null
                        : () =>
                              context.read<ChatBloc>().add(DismissAlarmEvent()),
                  ),
                  // "On 3 Dec you marked the alarm as not an emergency":
                  // on the entry, not in the report.
                  if (state.alarmNote case final note?)
                    Padding(
                      key: const Key('alarm_note'),
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md,
                        AppSpacing.sm,
                        AppSpacing.md,
                        0,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline,
                            size: 16,
                            color: Theme.of(context).colorScheme.outline,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Expanded(
                            child: Text(
                              note,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: switch (state) {
                      InitialChatState() || ChatDeletedState() => const Center(
                        child: CircularProgressIndicator(),
                      ),
                      _
                          when state.chat == null &&
                              state.pendingMessage == null =>
                        const _NewChatIntro(),
                      _ => _buildMessages(context, state),
                    },
                  ),
                  if (state.needsPlan) const PlanNeededCard(),
                  _buildMessageInput(context, state),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// The entry's topics are shown once it is classified for good: after
  /// the answer to the first reply's question, if it asked one.
  bool _settled(ChatState state, Chat chat) =>
      chat.isClassified &&
      EntrySettling.settledAt(
            state.chat?.messages ?? const [],
            confirmed: chat.classificationConfirmed,
            now: clock.now(),
          ) !=
          null;

  PreferredSizeWidget _buildAppBar(
    BuildContext context,
    ChatState state,
    Chat? chat,
  ) {
    // An entry opened again: its day and time. Everything on it is
    // changed by tapping it below, so no categories here.
    final dated = _viewing && chat != null && _onReceipt(state);
    final settled = chat != null && !dated && _settled(state, chat);
    return AppBar(
      titleSpacing: 0,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            dated
                ? entryDateTitle(chat.createdAt, context.locale.languageCode)
                : chat?.title ?? 'chat.new_title'.tr(),
            key: const Key('entry_title'),
            maxLines: dated ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          if (settled) ...[
            const SizedBox(height: 2),
            // Tapping the labels corrects them.
            InkWell(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              onTap: () => _editClassification(context, chat),
              // A 44 pt target, not just the small pencil.
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: TopicBadges(chat: chat, compact: true)),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.edit_outlined,
                      size: 18,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      semanticLabel: 'complaints.change'.tr(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
      // Not confirmed yet: a "Check category" chip under the title, with
      // the full width so the topic above is not cut off at large text.
      bottom: settled && !chat.classificationConfirmed
          ? PreferredSize(
              preferredSize: Size.fromHeight(
                MediaQuery.textScalerOf(context).scale(18) + 34,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    0,
                    AppSpacing.md,
                    AppSpacing.xs,
                  ),
                  child: ActionChip(
                    avatar: const Icon(Icons.fact_check_outlined, size: 18),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('chat.check_category'.tr()),
                    ),
                    backgroundColor: Theme.of(
                      context,
                    ).colorScheme.secondaryContainer,
                    side: BorderSide.none,
                    onPressed: () => _editClassification(context, chat),
                  ),
                ),
              ),
            )
          : null,
      // Title and the topic row, growing with the text size.
      toolbarHeight: dated
          ? math.max(
              kToolbarHeight,
              // Two lines; the bar's own title grows to 1.34 at most.
              16 +
                  2 *
                      24 *
                      math.min(1.34, MediaQuery.textScalerOf(context).scale(1)),
            )
          : settled
          ? 12 + MediaQuery.textScalerOf(context).scale(24) + 46
          : kToolbarHeight,
      actions: [
        if (chat != null)
          PopupMenuButton<_MenuAction>(
            onSelected: (action) => _onMenu(context, action, chat),
            itemBuilder: (_) => [
              PopupMenuItem(
                key: const Key('menu_edit_entry'),
                value: _MenuAction.edit,
                enabled: !state.isLoading,
                child: ListTile(
                  leading: const Icon(Icons.edit_calendar_outlined),
                  title: Text('entry_view.edit'.tr()),
                ),
              ),
              PopupMenuItem(
                value: _MenuAction.details,
                child: ListTile(
                  leading: const Icon(Icons.tune),
                  title: Text('chat.details'.tr()),
                ),
              ),
              PopupMenuItem(
                value: _MenuAction.summarize,
                child: ListTile(
                  leading: const Icon(Icons.auto_awesome_outlined),
                  title: Text('chat.summary_generate'.tr()),
                ),
              ),
              PopupMenuItem(
                value: _MenuAction.delete,
                child: ListTile(
                  leading: const Icon(
                    Icons.delete_outline,
                    color: MainColors.errorRed,
                  ),
                  title: Text('common.delete'.tr()),
                ),
              ),
            ],
          ),
      ],
    );
  }

  Future<void> _onMenu(
    BuildContext context,
    _MenuAction action,
    Chat chat,
  ) async {
    final bloc = context.read<ChatBloc>();
    final languageCode = context.locale.languageCode;
    switch (action) {
      case _MenuAction.edit:
        await _editEntry(context, chat);
      case _MenuAction.details:
        await _openDetails(context, chat);
      case _MenuAction.summarize:
        bloc.add(SummarizeChatEvent(languageCode: languageCode));
      case _MenuAction.delete:
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text('chat.delete_title'.tr()),
            content: Text('chat.delete_body'.tr()),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text('common.cancel'.tr()),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                style: TextButton.styleFrom(
                  foregroundColor: MainColors.errorRed,
                ),
                child: Text('common.delete'.tr()),
              ),
            ],
          ),
        );
        if (confirmed == true) bloc.add(DeleteChatEvent());
    }
  }

  Future<void> _editEntry(BuildContext context, Chat chat) async {
    final bloc = context.read<ChatBloc>();
    final messenger = ScaffoldMessenger.of(context);
    final languageCode = context.locale.languageCode;
    final edit = await showEntryEdit(
      context,
      chat: chat,
      words: bloc.state.chat?.messages
          .where((m) => m.isByUser)
          .firstOrNull
          ?.content,
    );
    if (edit == null || edit.isEmpty || bloc.isClosed) return;
    bloc.add(
      ChangeEntryEvent(
        at: edit.at,
        words: edit.words,
        languageCode: languageCode,
        onDone: () => messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('receipt.changed'.tr()))),
      ),
    );
  }

  Future<void> _openDetails(BuildContext context, Chat chat) async {
    final bloc = context.read<ChatBloc>();
    final languageCode = context.locale.languageCode;
    final result = await showEntryDetails(
      context,
      chat: chat,
      rated: getIt<ChatRepository>().givenSeverity(chat),
    );
    if (result == null || !context.mounted) return;

    if (result.title != chat.title || result.severity != null) {
      bloc.add(
        UpdateDetailsEvent(title: result.title, severity: result.severity),
      );
    }
    if (result.summarize) {
      bloc.add(SummarizeChatEvent(languageCode: languageCode));
    }
    if (result.editClassification) {
      await _editClassification(context, chat);
    }
  }

  Future<void> _editClassification(BuildContext context, Chat chat) async {
    final bloc = context.read<ChatBloc>();
    final result = await showComplaintEditor(
      context,
      topics: chat.topics,
      links: chat.conditionLinks,
    );
    if (result != null && result.topics.isNotEmpty) {
      bloc.add(
        ConfirmClassificationEvent(
          domain: result.topics.first.domain,
          tag: result.topics.first.tag,
          others: result.topics.skip(1).toList(),
          links: result.links,
        ),
      );
    }
  }

  static int _firstReply(List<Message> messages) {
    final own = messages.indexWhere((m) => m.isByUser);
    return own < 0 ? -1 : messages.indexWhere((m) => !m.isByUser, own);
  }

  /// Whether the entry shows as what was stored from it.
  static bool _onReceipt(ChatState state) =>
      state.chat != null &&
      state.receipt != null &&
      !state.receipt!.question &&
      _firstReply(state.chat!.messages) >= 0 &&
      state.safety == SafetyLevel.none;

  Widget _buildMessages(BuildContext context, ChatState state) {
    final chatWithMessages = state.chat;
    final messages = chatWithMessages?.messages ?? const [];
    final chat = chatWithMessages?.chat;

    // Worked out by the bloc once per turn (none while urgent help is
    // advised), not here on every streamed word.
    final questions = state.questions;
    final settledAt = chat == null
        ? null
        : EntrySettling.settledAt(
            messages,
            confirmed: chat.classificationConfirmed,
            now: clock.now(),
          );
    // A journal entry gets a receipt of what was stored instead of the
    // first message and its reply. Not where urgent help is advised (the
    // urgent reply stays in view), and not for a question to the app.
    final receipt = state.receipt;
    final firstOwn = messages.indexWhere((m) => m.isByUser);
    final firstReply = _firstReply(messages);
    final onReceipt = _onReceipt(state);
    // "Add it to your list?" is asked by the card under the latest reply,
    // so that reply doesn't ask it as well.
    final offer = 'questions.add_offer'.tr();
    final lastReply = messages.lastIndexWhere((m) => !m.isByUser);
    final offered = questions.any((q) => q.kind == ClarifyKind.addToList);
    String shown(int i, String content) =>
        offered && i == lastReply && content.endsWith(offer)
        ? content.substring(0, content.length - offer.length).trimRight()
        : content;
    // Build in reading order, then reverse so the list sticks to the bottom.
    final items = <Widget>[];
    for (var i = 0; i < messages.length; i++) {
      final message = messages[i];
      if (onReceipt && i == firstOwn) continue;
      if (onReceipt && i == firstReply && chat != null && receipt != null) {
        // A reading's note, "add it to your list?" and where the notes for
        // the GP are stay in view, and anything about support, a doctor or
        // urgent help always does.
        final cleared = state.alarmNote != null;
        final toRead = _replyView.toRead(message.content, cleared: cleared);
        // An entry opened again starts at the top: there, what has to be
        // read comes right under the words, not below everything saved.
        final onTop =
            _viewing &&
            state.pieces != null &&
            _replyView.hasAdvice(message.content, cleared: cleared);
        final text = !onTop && _replyInView(receipt, questions, message.content)
            ? shown(i, message.content)
            : toRead;
        final bubble = text == null
            ? null
            : MessageBubble(
                key: const Key('entry_reply'),
                content: text,
                isUser: false,
              );
        items.add(
          _receiptCard(
            context,
            chat,
            receipt,
            state.pieces,
            words: messages[firstOwn].content,
            advice: onTop ? bubble : null,
          ),
        );
        if (bubble != null && !onTop) items.add(bubble);
        if (toRead != null) _crisisCheckShown(chat.id, message.content);
      } else {
        if (i == firstReply && chat != null) {
          _crisisCheckShown(chat.id, message.content);
        }
        items.add(
          MessageBubble(
            content: message.isByUser
                ? message.content
                : shown(i, message.content),
            isUser: message.isByUser,
            timestamp: message.timestamp,
          ),
        );
      }
      // One card at most, under the reply after which the entry is
      // classified (the first reply, or the reply to the answer when the
      // first one asked something): a question (below) first, then "is
      // this right?", then similar entries once the category is settled.
      if (i == settledAt && chat != null && questions.isEmpty) {
        final checkCategory =
            chat.isClassified &&
            !chat.classificationConfirmed &&
            Clarifier.answered(chat.id).isEmpty;
        // The receipt has its own "Looks right" and "Fix".
        if (checkCategory && !onReceipt) {
          items.add(
            ClassificationCard(
              chat: chat,
              onConfirm: () =>
                  context.read<ChatBloc>().add(ConfirmClassificationEvent()),
              onChange: () => _editClassification(context, chat),
            ),
          );
        } else if (state.related.isNotEmpty &&
            state.safety == SafetyLevel.none) {
          items.add(
            RelatedEntriesCard(
              related: state.related,
              onOpen: (id) => Navigator.of(context).pushNamed(
                Routes.chat.path,
                arguments: ChatPageArgs(chatId: id),
              ),
            ),
          );
        }
      }
    }
    // The app's question about the entry, after the latest reply. Under a
    // receipt only "do you have it now?": the receipt asks for at most
    // one missing field itself.
    // Under a receipt also what a complaint is like ("Your headache: where
    // is it?") and what the user was doing when it started.
    // What a complaint is like and the things of the day are asked on the
    // receipt itself, as empty pieces ("Where? —").
    final asked = onReceipt
        ? questions
              .where(
                (q) => {
                  ClarifyKind.alarmNow,
                  ClarifyKind.addToList,
                  // Sore after training is noted as soreness, not counted:
                  // only this question can make it a complaint again.
                  ClarifyKind.soreness,
                  if (state.pieces == null) ...[
                    ClarifyKind.detail,
                    ClarifyKind.dayThing,
                  ],
                }.contains(q.kind),
              )
              .firstOrNull
        : questions.firstOrNull;
    if (asked != null && !state.isLoading && chat != null) {
      items.add(
        ClarifyCard(
          key: ValueKey(asked.id),
          question: asked,
          onAnswer: (a) => context.read<ChatBloc>().add(
            AnswerQuestionEvent(
              asked,
              a,
              languageCode: context.locale.languageCode,
            ),
          ),
        ),
      );
    }
    // The reply failed: the message is kept, and can be answered again.
    if (state.canRetry && !state.isLoading) {
      items.add(
        _RetryRow(
          onRetry: () => context.read<ChatBloc>().add(
            RetryReplyEvent(languageCode: context.locale.languageCode),
          ),
        ),
      );
    }
    if (state.pendingMessage != null) {
      items.add(MessageBubble(content: state.pendingMessage!, isUser: true));
    }
    if (state.partialReply case final partial? when partial.isNotEmpty) {
      items.add(MessageBubble(content: partial, isUser: false));
    } else if (state.isLoading) {
      items.add(const TypingIndicator());
    }

    const padding = EdgeInsets.fromLTRB(
      AppSpacing.md,
      AppSpacing.md,
      AppSpacing.md,
      AppSpacing.sm,
    );
    if (_viewing) {
      return SingleChildScrollView(
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: items,
        ),
      );
    }
    final reversed = items.reversed.toList();
    return ListView.builder(
      reverse: true,
      // Dragging the conversation hides the keyboard.
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: padding,
      itemCount: reversed.length,
      itemBuilder: (_, index) => reversed[index],
    );
  }

  final ReplyView _replyView = ReplyView();

  /// The first reply whose check after a remark about suicide or
  /// self-harm was counted as given.
  String? _checkCounted;

  /// The first reply is on screen: a check in it ("how are you doing
  /// now?") counts from here on, not when it was only stored.
  void _crisisCheckShown(String chatId, String reply) {
    if (_checkCounted == reply) return;
    _checkCounted = reply;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(getIt<ChatRepository>().crisisCheckShown(chatId));
      }
    });
  }

  static bool _replyInView(
    EntryReceipt receipt,
    List<ClarifyQuestion> questions,
    String reply,
  ) =>
      reply.contains('guide.visit'.tr()) ||
      reply.contains('guide.settle'.tr()) ||
      reply.contains('guide.settle_physio'.tr()) ||
      receipt.readings.isNotEmpty ||
      questions.any((q) => q.kind == ClarifyKind.addToList);

  /// Stores [edits] of the entry's pieces, then says so with "Undo".
  /// Where the last "Undo" was shown, to take it away with the entry.
  ScaffoldMessengerState? _undoMessenger;
  bool _undoShown = false;

  void _storePieces(BuildContext context, List<PieceEdit> edits) {
    if (edits.isEmpty) return;
    final bloc = context.read<ChatBloc>();
    final messenger = _undoMessenger = ScaffoldMessenger.of(context);
    final removed = edits.any(
      (e) =>
          e is RemoveDetail ||
          e is RemoveThing ||
          e is RemoveComplaint ||
          e is RemoveMedicine ||
          e is RemoveActivity ||
          (e is RemoveReading && edits.length == 1),
    );
    bloc.add(
      EditPieceEvent(
        edits,
        languageCode: context.locale.languageCode,
        onDone: (before) {
          _undoShown = true;
          messenger
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  (removed ? 'pieces.removed' : 'receipt.changed').tr(),
                ),
                action: SnackBarAction(
                  key: const Key('piece_undo'),
                  label: 'pieces.undo'.tr(),
                  onPressed: () {
                    if (!bloc.isClosed) bloc.add(UndoPiecesEvent(before));
                  },
                ),
              ),
            );
        },
      ),
    );
  }

  /// Opens the control for [piece] (or the piece of [add]) and stores what
  /// was set.
  Future<void> _editPiece(
    BuildContext context, {
    EntryPiece? piece,
    AddOption? add,
  }) async {
    final edits = await showPieceEditor(context, piece: piece, add: add);
    if (edits == null || !context.mounted) return;
    _storePieces(context, edits);
  }

  /// "Add something I missed": another complaint, a medicine, exercise or
  /// a reading.
  Future<void> _addMissed(BuildContext context, Chat chat) async {
    final o = await showAddMenu(
      context,
      title: 'receipt.add_missed'.tr(),
      groups: const [
        AddGroup([
          AddOption(PieceKind.complaint),
          AddOption(PieceKind.medicine),
          AddOption(PieceKind.activity),
          AddOption(PieceKind.reading),
        ]),
      ],
    );
    if (o == null || !context.mounted) return;
    await _addOption(context, chat, o);
  }

  Future<void> _addOption(BuildContext context, Chat chat, AddOption o) async {
    if (o.kind == PieceKind.complaint) {
      await _editClassification(context, chat);
    } else {
      await _editPiece(context, add: o);
    }
  }

  Widget _receiptCard(
    BuildContext context,
    Chat chat,
    EntryReceipt receipt,
    EntryPieces? pieces, {
    required String words,
    Widget? advice,
  }) {
    final bloc = context.read<ChatBloc>();
    Future<void> correct(ReceiptItem item, {bool severityOnly = false}) async {
      final change = await showReceiptCorrection(
        context,
        item,
        severityOnly: severityOnly,
      );
      if (change == null || !context.mounted) return;
      if (change.remove) {
        // Taken off: with "Undo".
        _storePieces(context, [RemoveComplaint(change.topic)]);
        return;
      }
      bloc.add(CorrectItemEvent(change));
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('receipt.changed'.tr())));
    }

    final note = receipt.question
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PatternReceiptNote(
                key: ValueKey('note|${chat.id}|${chat.updatedAt}'),
                day: receipt.at,
                complaints: {
                  for (final t in chat.topics)
                    if (ComplaintCounts.isComplaint(t))
                      ComplaintCounts.keyOf(t),
                },
              ),
              // A challenge the entry starts, or one it talks about.
              ChallengeOfferCard(
                key: ValueKey('challenge|${chat.id}|${chat.updatedAt}'),
                entryId: chat.id,
                text: getIt<ChatRepository>().userWords(chat),
                day: receipt.at,
                urgent: getIt<ChatRepository>().isAlarm(chat),
              ),
            ],
          );
    Future<void> guess(ReceiptItem g) async {
      final keep = await showGuessQuestion(context, g.topic!);
      if (keep == null || !context.mounted) return;
      bloc.add(SettleGuessEvent(g.topic!, keep: keep));
    }

    // Opened again: the words, what was saved, one way to change it.
    if (_viewing && pieces != null) {
      return SavedEntryView(
        words: words,
        receipt: receipt,
        pieces: pieces,
        languageCode: context.locale.languageCode,
        onItem: correct,
        onGuess: guess,
        onPiece: (p) => _editPiece(context, piece: p),
        onAdd: (o) => _addOption(context, chat, o),
        note: note,
        advice: advice,
        onEdit: () => _editEntry(context, chat),
      );
    }
    return ReceiptCard(
      pieces: pieces,
      onPiece: (p) => _editPiece(context, piece: p),
      onSkip: (p) => _storePieces(context, [
        if (p.ask case final q?)
          AnswerAsk(q, ClarifyAnswer.skip)
        else
          const SkipSeverity(),
      ]),
      onAdd: (o) => _editPiece(context, add: o),
      receipt: receipt,
      languageCode: context.locale.languageCode,
      details: SymptomDetails.entryLines(
        chat.id,
        (key) =>
            [
              for (final t in chat.topics)
                if (ComplaintCounts.keyOf(t) == key) t.label((k) => k.tr()),
            ].firstOrNull ??
            key,
        (k, {args}) => k.tr(namedArgs: args),
      ),
      marks: [
        for (final ms in SymptomDetails.entryMarks(chat.id).values) ...ms,
      ],
      checked: chat.classificationConfirmed,
      note: note,
      onItem: correct,
      onGuess: guess,
      onAddMissed: () => pieces == null
          ? _editClassification(context, chat)
          : _addMissed(context, chat),
      onLooksRight: () => bloc.add(ConfirmClassificationEvent()),
      onFix: () => _editClassification(context, chat),
      onFollowUp: (_) {
        final main = receipt.complaints.firstOrNull;
        if (main != null) correct(main, severityOnly: true);
      },
    );
  }

  void _send(BuildContext context) => _sendTo(context.read<ChatBloc>());

  void _sendTo(ChatBloc bloc) {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;
    final firstLine = widget.firstLine && bloc.state.chat == null;
    if (firstLine) {
      if (FirstLine.claimed) return;
      FirstLine.claim();
    }
    if (_listening) {
      _sentWhileListening = true;
      getIt<SpeechInput>().stop();
    }
    _messageController.clear();
    _expectMap();
    bloc.add(
      SendMessageEvent(
        message: text,
        languageCode: context.locale.languageCode,
        firstLine: firstLine,
      ),
    );
  }

  Widget _buildMessageInput(BuildContext context, ChatState state) {
    final scheme = Theme.of(context).colorScheme;
    final isLoading = state.isLoading;
    final hasMessages = state.chat?.hasMessages ?? false;

    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md - 4,
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(
          top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                controller: _messageController,
                enabled: state is! InitialChatState,
                minLines: 1,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.newline,
                decoration: InputDecoration(
                  hintText:
                      (_listening
                              ? 'chat.speech_listening'
                              : hasMessages && _viewing
                              ? 'entry_view.hint_add'
                              : hasMessages
                              ? 'chat.hint_reply'
                              : 'chat.hint_first')
                          .tr(),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    borderSide: BorderSide.none,
                  ),
                  fillColor: scheme.surfaceContainerHighest.withValues(
                    alpha: 0.6,
                  ),
                ),
              ),
            ),
            if (_canSpeak == true) ...[
              const SizedBox(width: AppSpacing.xs),
              IconButton(
                tooltip: (_listening ? 'chat.speech_stop' : 'chat.speech_start')
                    .tr(),
                iconSize: 24,
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  backgroundColor: _listening ? scheme.errorContainer : null,
                  foregroundColor: _listening
                      ? scheme.onErrorContainer
                      : scheme.onSurfaceVariant,
                ),
                onPressed: isLoading || state is InitialChatState
                    ? null
                    : _toggleSpeech,
                icon: Icon(_listening ? Icons.stop : Icons.mic_none),
              ),
            ],
            const SizedBox(width: AppSpacing.sm),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _messageController,
              builder: (context, value, _) {
                final canSend = !isLoading && value.text.trim().isNotEmpty;
                return IconButton.filled(
                  tooltip: 'chat.send'.tr(),
                  iconSize: 22,
                  style: IconButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    backgroundColor: scheme.primary,
                    foregroundColor: scheme.onPrimary,
                    disabledBackgroundColor: scheme.surfaceContainerHighest,
                  ),
                  onPressed: canSend ? () => _send(context) : null,
                  icon: isLoading
                      ? SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: scheme.primary,
                          ),
                        )
                      : const Icon(Icons.arrow_upward),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _NewChatIntro extends StatelessWidget {
  const _NewChatIntro();

  static const _tips = [
    (Icons.schedule, 'chat.tip_when'),
    (Icons.speed, 'chat.tip_severity'),
    (Icons.swap_vert, 'chat.tip_triggers'),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        const SizedBox(height: AppSpacing.lg),
        Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.spa_outlined, size: 36, color: scheme.primary),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        Text(
          'chat.intro_title'.tr(),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'chat.intro_body'.tr(),
          textAlign: TextAlign.center,
          style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
        ),
        const SizedBox(height: AppSpacing.lg),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Column(
              children: [
                for (final (icon, key) in _tips)
                  ListTile(
                    leading: Icon(icon),
                    title: Text(key.tr(), style: const TextStyle(fontSize: 14)),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.phonelink_lock, size: 16, color: scheme.primary),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'shell.private_note'.tr(),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Under a message whose reply failed: it is saved, and can be answered
/// again without typing it twice.
class _RetryRow extends StatelessWidget {
  const _RetryRow({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 18, color: scheme.error),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              'chat.reply_failed'.tr(),
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
          ),
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text('chat.try_again'.tr()),
          ),
        ],
      ),
    );
  }
}
