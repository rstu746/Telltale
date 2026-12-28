import 'package:advice_log/services/health/health_sample.dart';

/// Where device health data comes from. The app only reads; it never writes
/// to Apple Health or Health Connect.
abstract class HealthSource {
  /// "Apple Health" or "Health Connect".
  String get platformName;

  /// Whether the platform store is present (Health Connect may need to be
  /// installed on older Android versions).
  Future<bool> isAvailable();

  /// Shows the system permission sheet. Returns false when the user cannot
  /// grant access. iOS never reveals whether read access was denied.
  Future<bool> requestAccess();

  /// Opens the store page to install Health Connect (Android only).
  Future<void> install();

  /// Samples between [from] and [to]. Failing data types are skipped and
  /// listed in [failures].
  Future<List<HealthSample>> read(DateTime from, DateTime to);

  /// The data types the last [read] could not get, with why ("WORKOUT:
  /// timed out"), so a sync that finds nothing can say so.
  List<String> get failures;
}
