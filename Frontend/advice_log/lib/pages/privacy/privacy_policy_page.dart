import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shows the privacy policy bundled with the app (the same file is
/// published in the repository for the App Store listing).
class PrivacyPolicyPage extends StatelessWidget {
  const PrivacyPolicyPage({super.key});

  static Future<String> load(String languageCode) => rootBundle.loadString(
    'assets/privacy/privacy_policy_${languageCode == 'nl' ? 'nl' : 'en'}.md',
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('settings.privacy_policy'.tr())),
      body: FutureBuilder<String>(
        future: load(context.locale.languageCode),
        builder: (context, snapshot) {
          final text = snapshot.data;
          if (text == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              0,
              AppSpacing.md,
              AppSpacing.xl,
            ),
            children: [
              for (final line in text.split('\n')) ?_line(context, line),
            ],
          );
        },
      ),
    );
  }

  /// A tiny Markdown subset: headings, bullets and paragraphs.
  static Widget? _line(BuildContext context, String line) {
    final scheme = Theme.of(context).colorScheme;
    if (line.trim().isEmpty) return const SizedBox(height: AppSpacing.sm);
    if (line.startsWith('# ')) {
      // The app bar already shows the title.
      return null;
    }
    if (line.startsWith('## ')) {
      return Padding(
        padding: const EdgeInsets.only(top: AppSpacing.md),
        child: Text(
          line.substring(3),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
      );
    }
    if (line.startsWith('- ')) {
      return Padding(
        padding: const EdgeInsets.only(top: 4, left: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('•  ', style: TextStyle(color: scheme.primary)),
            Expanded(
              child: Text(
                line.substring(2),
                style: const TextStyle(height: 1.4),
              ),
            ),
          ],
        ),
      );
    }
    return Text(line, style: const TextStyle(height: 1.45));
  }
}
