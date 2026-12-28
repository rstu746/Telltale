import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/speech_input.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'launch_harness.dart';

class _Speech implements SpeechInput {
  void Function(String words, bool done)? words;
  void Function()? stopped;

  @override
  Future<bool> available(String localeId) async => true;

  @override
  Future<bool> start(
    String localeId, {
    required void Function(String words, bool done) onWords,
    required void Function() onStopped,
  }) async {
    stopped = onStopped;
    words = onWords;
    return true;
  }

  @override
  Future<void> stop() async {
    // As the plugin: it says so a moment later, not inside the call.
    await Future<void>.delayed(Duration.zero);
    stopped?.call();
  }
}

/// The Write sheet: Save in view above the keyboard, the microphone in the
/// text box.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  useLaunchApp();

  Future<void> open(
    WidgetTester tester, {
    required Phone phone,
    Locale locale = english,
    double text = 1,
  }) async {
    getIt.unregister<SpeechInput>();
    getIt.registerLazySingleton<SpeechInput>(_Speech.new);
    await startApp(tester, phone: phone, locale: locale, text: text);
    await tapAndSettle(tester, find.byKey(const Key('write_button')));
  }

  for (final phone in phones) {
    for (final locale in [english, dutch]) {
      for (final text in [1.0, 2.0]) {
        final name =
            '$locale ${phone.size.width.round()}x${phone.size.height.round()} '
            'at ${text}x';
        testWidgets('Save is above the keyboard, $name', (tester) async {
          await open(tester, phone: phone, locale: locale, text: text);
          await showKeyboard(tester, phone.keyboard);
          await tester.enterText(
            find.byKey(const Key('write_text')),
            'Headache again after a short night, about 6/10',
          );
          await settle(tester);

          final save = find.byKey(const Key('write_save'));
          expect(
            tester.getRect(save).bottom,
            lessThanOrEqualTo(phone.size.height - phone.keyboard),
          );
          expect(tester.getRect(save).top, greaterThan(phone.top));
          expect(save.hitTestable(), findsOneWidget);
          // The microphone too, once something is written.
          final mic = tester.getRect(
            find
                .ancestor(
                  of: find.byIcon(Icons.mic_rounded),
                  matching: find.byType(InkWell),
                )
                .first,
          );
          expect(mic.bottom, lessThanOrEqualTo(tester.getRect(save).top));

          // The quick buttons stay reachable.
          for (final key in ['input_pain', 'input_reading', 'quick_screens']) {
            final chip = find.byKey(Key(key));
            if (chip.evaluate().isEmpty) continue;
            await tester.ensureVisible(chip);
            await settle(tester);
            expect(chip.hitTestable(), findsOneWidget, reason: key);
          }
          expect(save.hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('the microphone is in the text box, ${phone.size.width}', (
      tester,
    ) async {
      await open(tester, phone: phone);
      final box = tester.getRect(find.byKey(const Key('write_box')));
      final mic = find.ancestor(
        of: find.byIcon(Icons.mic_rounded),
        matching: find.byType(InkWell),
      );
      final size = tester.getSize(mic.first);
      expect(size.width, greaterThanOrEqualTo(44));
      expect(size.height, greaterThanOrEqualTo(44));
      expect(box.contains(tester.getCenter(mic.first)), isTrue);
      final words = find.text('write.tap_to_speak'.tr());
      expect(box.contains(tester.getCenter(words)), isTrue);
      expect(find.bySemanticsLabel('chat.speech_start'.tr()), findsOneWidget);

      // Recording is plain to see: a stop button and the words say so.
      await tapAndSettle(tester, mic.first);
      expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
      expect(find.text('write.listening'.tr()), findsOneWidget);
      expect(find.bySemanticsLabel('chat.speech_stop'.tr()), findsOneWidget);

      await tapAndSettle(tester, find.byIcon(Icons.stop_rounded));
      expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
      expect(find.text('write.tap_to_speak'.tr()), findsOneWidget);
    });

    testWidgets('what it hears stays on screen at the largest text, '
        '${phone.size.width}', (tester) async {
      await open(tester, phone: phone, text: 2);
      // Scrolled down to the buttons first.
      await tester.ensureVisible(find.byKey(const Key('input_reading')));
      await settle(tester);
      final speech = getIt<SpeechInput>() as _Speech;
      final mic = find.byIcon(Icons.mic_rounded, skipOffstage: false);
      await tester.ensureVisible(mic);
      await tapAndSettle(tester, mic);
      speech.words!('Headache again after a short night, ' * 5, false);
      await settle(tester);

      final box = tester.getRect(find.byKey(const Key('write_box')));
      final save = tester.getRect(find.byKey(const Key('write_save')));
      expect(box.top, greaterThanOrEqualTo(phone.top));
      expect(box.bottom, lessThanOrEqualTo(save.top));
      expect(find.byIcon(Icons.stop_rounded).hitTestable(), findsOneWidget);
      await tapAndSettle(tester, find.byIcon(Icons.stop_rounded));
      expect(tester.takeException(), isNull);
    });
  }
}
