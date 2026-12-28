import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Closes the keyboard. Unfocusing alone has left it open on iOS when the
/// focused field stays alive off screen (a page in a PageView, a tab in an
/// IndexedStack), so the keyboard is also told to hide.
void hideKeyboard() {
  FocusManager.instance.primaryFocus?.unfocus();
  SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
}

/// Hides the keyboard whenever a screen opens or closes: a keyboard carried
/// over to the next screen covers its buttons and the tab bar.
class KeyboardDismissObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      hideKeyboard();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      hideKeyboard();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      hideKeyboard();
}

/// Tapping outside a text field closes the keyboard, as in iOS apps.
class TapOutsideToHideKeyboard extends StatelessWidget {
  const TapOutsideToHideKeyboard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    // Taps on buttons and fields win the gesture arena; this only gets
    // taps on empty space.
    onTap: hideKeyboard,
    child: child,
  );
}
