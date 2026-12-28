import 'package:advice_log/services/timings.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// The app's version under About. Tapped 7 times, it opens the hidden
/// [TimingPage], for checking how fast the AI is on a real phone.
class VersionTile extends StatefulWidget {
  const VersionTile({super.key, this.version});

  /// The version to show; read from the app when null.
  final String? version;

  /// Taps that open the Timing page.
  static const int taps = 7;

  @override
  State<VersionTile> createState() => _VersionTileState();
}

class _VersionTileState extends State<VersionTile> {
  int _taps = 0;
  DateTime? _last;
  late final Future<String?> _version = widget.version != null
      ? Future.value(widget.version)
      : _read();

  static Future<String?> _read() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return '${info.version} (${info.buildNumber})';
    } catch (_) {
      return null;
    }
  }

  void _tap() {
    final now = DateTime.now();
    // Taps more than 2 seconds apart start again.
    if (_last == null || now.difference(_last!) > const Duration(seconds: 2)) {
      _taps = 0;
    }
    _last = now;
    _taps++;
    if (_taps < VersionTile.taps) return;
    _taps = 0;
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const TimingPage()));
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: _version,
      builder: (context, snap) => ListTile(
        leading: const Icon(Icons.info_outline),
        title: Text('settings.version'.tr()),
        subtitle: Text(
          snap.data ??
              (snap.connectionState == ConnectionState.done
                  ? 'settings.version_unknown'.tr()
                  : ''),
        ),
        onTap: _tap,
      ),
    );
  }
}

/// How long the slow things took on this phone: saving, the model's
/// background reads, loading the model. The last [Timings.max], with the
/// median and 95th percentile per kind, and a Copy button (plain text).
class TimingPage extends StatelessWidget {
  const TimingPage({super.key});

  static String kindName(TimingKind k) => 'timing.kind.${k.name}'.tr();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final small = TextStyle(color: scheme.onSurfaceVariant, fontSize: 13);
    return Scaffold(
      appBar: AppBar(
        title: Text('timing.title'.tr()),
        actions: [
          IconButton(
            tooltip: 'timing.clear'.tr(),
            icon: const Icon(Icons.delete_outline),
            onPressed: Timings.clear,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.copy),
        label: Text('timing.copy'.tr()),
        onPressed: () async {
          final messenger = ScaffoldMessenger.of(context);
          await Clipboard.setData(
            ClipboardData(text: Timings.asText(title: 'Telltale timing')),
          );
          messenger.showSnackBar(SnackBar(content: Text('timing.copied'.tr())));
        },
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: Timings.changed,
        builder: (context, _, _) {
          final all = Timings.all().reversed.toList();
          final time = DateFormat('d MMM HH:mm:ss', context.locale.toString());
          return ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.md,
              96,
            ),
            children: [
              Text('timing.intro'.tr(), style: small),
              const SizedBox(height: AppSpacing.md),
              for (final kind in TimingKind.values)
                if (Timings.stats(kind) case final s?)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(kindName(kind)),
                    subtitle: Text(
                      'timing.summary'.tr(
                        namedArgs: {
                          'p50': '${s.p50}',
                          'p95': '${s.p95}',
                          'n': '${s.n}',
                        },
                      ),
                    ),
                  ),
              const Divider(),
              if (all.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Text('timing.empty'.tr(), style: small),
                ),
              for (final t in all)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(kindName(t.kind)),
                  subtitle: Text(time.format(t.at)),
                  trailing: Text(
                    t.ok
                        ? '${t.ms} ms'
                        : '${t.ms} ms · ${'timing.failed'.tr()}',
                    style: TextStyle(
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: t.ok ? null : scheme.error,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
