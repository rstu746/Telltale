import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/plus_service.dart';

/// One check for everything that needs a plan or the trial: new entries,
/// patterns and specialist reports. Reading, searching, exporting, backups,
/// a GP report of what was already written, safety messages and vetted
/// answers never need it.
abstract final class Access {
  /// A plan or the trial is active. True without a [PlusService] (tests and
  /// tools that run without the store).
  static bool get has =>
      !getIt.isRegistered<PlusService>() || getIt<PlusService>().hasAccess;
}
