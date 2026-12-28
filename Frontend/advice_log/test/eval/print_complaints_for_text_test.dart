// Prints the clauses and complaints for TEXT (debugging aid).
//   TEXT="..." flutter test test/eval/print_complaints_for_text_test.dart
import 'dart:io';

import 'package:advice_log/services/complaint_finder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final text = Platform.environment['TEXT'];
  test(
    'prints the clauses and complaints of TEXT',
    () async {
      for (final (a, b) in ComplaintFinder.clauses(text!)) {
        // ignore: avoid_print
        print('clause: ${text.substring(a, b)}');
      }
      // ignore: avoid_print
      print(await ComplaintFinder().find(text));
    },
    skip: text == null ? 'set TEXT' : false,
  );
}
