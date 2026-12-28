import 'package:advice_log/services/health/health_sample.dart';
import 'package:advice_log/services/health/health_source.dart';

/// In-memory stand-in for Apple Health / Health Connect.
class FakeSource implements HealthSource {
  FakeSource(this.samples, {this.available = true, this.granted = true});

  final List<HealthSample> samples;
  final bool available;
  final bool granted;
  final reads = <(DateTime, DateTime)>[];

  /// How often access was asked for.
  int asked = 0;

  @override
  String get platformName => 'Apple Health';

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> requestAccess() async {
    asked++;
    return granted;
  }

  @override
  Future<void> install() async {}

  @override
  List<String> failures = [];

  @override
  Future<List<HealthSample>> read(DateTime from, DateTime to) async {
    reads.add((from, to));
    return samples
        .where((x) => !x.to.isBefore(from) && !x.from.isAfter(to))
        .toList();
  }
}
