import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_localizations.dart';
import '../services/platform_caps.dart';
import '../services/update_checker.dart';
import '../theme.dart';
import 'haptics.dart';
import 'sheet_shell.dart';

/// 新版本操作面板：iOS 提供未签名 IPA 下载 + AltStore/SideStore 更新源；
/// Android 提供 APK 下载；其余平台走发布页。
Future<void> showUpdateSheet(BuildContext context, UpdateInfo info) {
  ZrHaptics.tap();
  return showZrSheet<void>(
    context: context,
    maxHeightFactor: 0.88,
    builder: (_) => _UpdateSheet(info: info),
  );
}

class _UpdateSheet extends StatelessWidget {
  const _UpdateSheet({required this.info});

  final UpdateInfo info;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final zt = context.zt;
    final ios = PlatformCaps.isIOS;
    final android = PlatformCaps.isAndroid;
    final notes = info.releaseNotes;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: zt.accent.withValues(alpha: 0.12),
                ),
                child: Icon(
                  Icons.system_update_alt,
                  color: zt.accent,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.settingsUpdateAvailable(info.latestVersion),
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: zt.textHi,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      l10n.settingsUpdateCurrentToLatest(
                        info.currentVersion,
                        info.latestVersion,
                      ),
                      style: TextStyle(fontSize: 12, color: zt.textLo),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: Icon(Icons.close, size: 20, color: zt.textLo),
              ),
            ],
          ),
          if (notes != null) ...[
            const SizedBox(height: 14),
            Text(
              l10n.settingsUpdateReleaseNotes,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: zt.textHi,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: zt.surfaceHi,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: zt.hairline, width: 0.8),
              ),
              child: Text(
                notes,
                maxLines: 8,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, height: 1.5, color: zt.textLo),
              ),
            ),
          ],
          if (ios) ...[
            const SizedBox(height: 14),
            _Hint(text: l10n.settingsUpdateIosHint),
          ],
          if (ios && info.ipaUrl != null) ...[
            const SizedBox(height: 14),
            FilledButton.icon(
              key: const Key('update-download-ipa'),
              onPressed: () => _open(context, info.ipaUrl!),
              icon: const Icon(Icons.download),
              label: Text(l10n.settingsUpdateDownloadIpa),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('update-altstore-source'),
              onPressed: () => _copySource(context),
              icon: const Icon(Icons.copy_all_outlined),
              label: Text(l10n.settingsUpdateAltStoreSource),
            ),
            const SizedBox(height: 6),
            SelectableText(
              kAltStoreSourceUrl,
              style: TextStyle(fontSize: 10.5, color: zt.textLo),
            ),
          ],
          if (ios && info.ipaUrl == null) ...[
            const SizedBox(height: 14),
            _Hint(text: l10n.settingsUpdateNoIpa),
          ],
          if (android && info.apkUrl != null) ...[
            const SizedBox(height: 14),
            FilledButton.icon(
              key: const Key('update-download-apk'),
              onPressed: () => _open(context, info.apkUrl!),
              icon: const Icon(Icons.download),
              label: Text(l10n.settingsUpdateDownloadApk),
            ),
          ],
          const SizedBox(height: 12),
          TextButton.icon(
            key: const Key('update-open-release'),
            onPressed: () => _open(context, info.releaseUrl),
            icon: const Icon(Icons.open_in_new, size: 17),
            label: Text(l10n.settingsUpdateOpenRelease),
          ),
        ],
      ),
    );
  }

  Future<void> _open(BuildContext context, String url) async {
    var ok = false;
    try {
      ok = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      ok = false;
    }
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context)!.settingsUpdateOpenFailed,
          ),
        ),
      );
    }
  }

  Future<void> _copySource(BuildContext context) async {
    await Clipboard.setData(
      const ClipboardData(text: kAltStoreSourceUrl),
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          AppLocalizations.of(context)!.settingsUpdateSourceCopied,
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final zt = context.zt;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: zt.accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: zt.accent.withValues(alpha: 0.25),
          width: 0.8,
        ),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11.5, height: 1.5, color: zt.textLo),
      ),
    );
  }
}
