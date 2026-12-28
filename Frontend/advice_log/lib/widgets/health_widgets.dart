import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/local_format.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Asks for read access to Apple Health / Health Connect, imports the last
/// 30 days and refreshes every tab.
Future<void> connectHealth(BuildContext context) async {
  final repository = getIt<HealthRepository>();
  final messenger = ScaffoldMessenger.of(context);
  final platform = repository.platformName;
  final result = await repository.connect();
  if (!context.mounted) return;
  refreshAll(context);
  final isAndroid = defaultTargetPlatform == TargetPlatform.android;
  messenger.showSnackBar(
    SnackBar(
      content: Text(switch (result) {
        HealthConnectResult.connected => 'health.connected'.tr(
          namedArgs: {'platform': platform},
        ),
        HealthConnectResult.unavailable => 'health.unavailable'.tr(
          namedArgs: {'platform': platform},
        ),
        HealthConnectResult.denied => 'health.denied'.tr(),
      }),
      action: result == HealthConnectResult.unavailable && isAndroid
          ? SnackBarAction(
              label: 'health.install'.tr(),
              onPressed: repository.installPlatformApp,
            )
          : null,
    ),
  );
}

class HealthFormat {
  /// "7 h 05 min" / "7 u 05 min".
  static String duration(num minutes) {
    final m = minutes.round();
    return 'health.hours_minutes'.tr(
      namedArgs: {'h': '${m ~/ 60}', 'm': (m % 60).toString().padLeft(2, '0')},
    );
  }

  /// "9,029" / "9.029".
  static String steps(num steps, BuildContext context) =>
      LocalFormat.whole(steps, locale: context.locale.toString());

  static String bpm(num value) => '${value.round()} bpm';

  /// "2,690 kcal" / "2.690 kcal".
  static String kcal(num value) => '${LocalFormat.whole(value)} kcal';

  static String minutes(num value) =>
      'health.minutes'.tr(namedArgs: {'m': '${value.round()}'});
}

/// One device metric with the person's own usual value underneath.
class HealthStatTile extends StatelessWidget {
  const HealthStatTile({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    this.usual,
  });

  final IconData icon;
  final Color color;
  final String label;
  final String? value;
  final String? usual;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm + 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value ?? '–',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          if (usual != null)
            Text(
              'health.usual'.tr(namedArgs: {'value': usual!}),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}

/// Colours for device metrics, distinct from the mood/energy series.
class HealthColors {
  static const sleep = Color(0xFF6C5DD3);
  static const steps = Color(0xFF0F7B6C);
  static const heart = Color(0xFFD64545);
  static const active = Color(0xFFE08A1E);
  static const energy = Color(0xFFE4572E);
}
