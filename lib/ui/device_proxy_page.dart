import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_localizations.dart';
import '../models/device.dart';
import '../models/device_label.dart';
import '../services/device_proxy.dart';
import '../state/proxy.dart';
import '../state/session_pool.dart';
import '../theme.dart';
import 'haptics.dart';
import 'section_label.dart';

/// 设备代理设置页（设置 → 网络代理 → 设备代理）。
///
/// 每台绑定设备独立保存一个代理地址；下发能力见 [DeviceProxyService]。
class DeviceProxyPage extends ConsumerWidget {
  const DeviceProxyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final devices = ref
        .watch(deviceListProvider)
        .where((d) => !d.unsupported)
        .toList(growable: false);
    final supported = ref.watch(deviceProxySupportedProvider);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: context.zt.textLo),
          onPressed: () => Navigator.of(context).pop(),
        ),
        titleSpacing: 0,
        title: Text(
          l10n.deviceProxyTitle,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
            color: context.zt.textHi,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            _IntroCard(text: l10n.deviceProxyIntro),
            if (supported.value == false) ...[
              const SizedBox(height: 12),
              _UnsupportedBanner(text: l10n.deviceProxyUnsupported),
            ],
            const SizedBox(height: 16),
            SectionLabel(l10n.deviceProxyDevices(devices.length)),
            if (devices.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
                child: Text(
                  l10n.deviceProxyNoDevices,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: context.zt.textLo,
                  ),
                ),
              )
            else
              _ProxyDeviceCard(devices: devices),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 0, 2, 0),
              child: Text(
                l10n.deviceProxyFootnote,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.5,
                  color: context.zt.textTertiary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IntroCard extends StatelessWidget {
  const _IntroCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final zt = context.zt;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: zt.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: zt.hairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: zt.accentSubtle,
            ),
            child: Icon(Icons.vpn_lock_outlined, size: 17, color: zt.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12, height: 1.5, color: zt.textLo),
            ),
          ),
        ],
      ),
    );
  }
}

class _UnsupportedBanner extends StatelessWidget {
  const _UnsupportedBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final zt = context.zt;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: zt.warn.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: zt.warn.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, size: 17, color: zt.warn),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 11.5, height: 1.5, color: zt.textLo),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProxyDeviceCard extends StatelessWidget {
  const _ProxyDeviceCard({required this.devices});

  final List<RemoteDevice> devices;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.zt.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.zt.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < devices.length; i++) ...[
            if (i > 0)
              Container(
                height: 1,
                margin: const EdgeInsets.symmetric(horizontal: 14),
                color: context.zt.hairline,
              ),
            _ProxyDeviceTile(device: devices[i]),
          ],
        ],
      ),
    );
  }
}

class _ProxyDeviceTile extends ConsumerWidget {
  const _ProxyDeviceTile({required this.device});

  final RemoteDevice device;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final zt = context.zt;
    final raw = (device.params[kDeviceProxyParamKey] ?? '').trim();
    final endpoint = ProxyEndpoint.tryParse(raw);
    final broken = raw.isNotEmpty && endpoint == null;
    final subtitle = raw.isEmpty
        ? l10n.deviceProxyDirect
        : (endpoint?.url ?? l10n.deviceProxyInvalidStored);
    final color = broken ? zt.warn : zt.accent;
    return InkWell(
      onTap: () => _edit(context, ref),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: color.withValues(alpha: 0.10),
              ),
              child: Icon(
                broken ? Icons.error_outline : Icons.vpn_lock_outlined,
                size: 17,
                color: color,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    device.displayName(l10n),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: zt.textHi,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: broken ? zt.warn : zt.textLo,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Icon(Icons.chevron_right, color: zt.textLo),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    final current = (device.params[kDeviceProxyParamKey] ?? '').trim();
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _ProxyEditDialog(
        deviceName: device.displayName(l10n),
        initial: current,
      ),
    );
    if (value == null || !context.mounted) return;
    final result = await ref
        .read(deviceListProvider.notifier)
        .setProxy(device.id, value);
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (result == null) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.deviceProxyInvalid)));
      return;
    }
    if (!result.supported) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.deviceProxySavedUnsupported)),
      );
      return;
    }
    if (result.error != null) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.deviceProxyApplyFailed)),
      );
      return;
    }
    ZrHaptics.success();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          value.isEmpty ? l10n.deviceProxyCleared : l10n.deviceProxySaved,
        ),
      ),
    );
  }
}

class _ProxyEditDialog extends StatefulWidget {
  const _ProxyEditDialog({required this.deviceName, required this.initial});

  final String deviceName;
  final String initial;

  @override
  State<_ProxyEditDialog> createState() => _ProxyEditDialogState();
}

class _ProxyEditDialogState extends State<_ProxyEditDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final l10n = AppLocalizations.of(context)!;
    final text = _controller.text.trim();
    if (text.isEmpty) {
      Navigator.pop(context, '');
      return;
    }
    final endpoint = ProxyEndpoint.tryParse(text);
    if (endpoint == null) {
      setState(() => _error = l10n.deviceProxyInvalid);
      return;
    }
    Navigator.pop(context, endpoint.url);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(widget.deviceName),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('device-proxy-field'),
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              style: zrMono(fontSize: 13, weight: FontWeight.w400),
              decoration: InputDecoration(
                labelText: l10n.deviceProxyFieldLabel,
                hintText: 'http://127.0.0.1:7890',
                errorText: _error,
                helperText: l10n.deviceProxyFieldHint,
                helperMaxLines: 3,
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _save(),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.initial.isNotEmpty)
          TextButton(
            key: const Key('device-proxy-clear'),
            onPressed: () => Navigator.pop(context, ''),
            child: Text(l10n.deviceProxyClear),
          ),
        TextButton(
          key: const Key('device-proxy-cancel'),
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          key: const Key('device-proxy-save'),
          onPressed: _save,
          child: Text(l10n.deviceProxySave),
        ),
      ],
    );
  }
}
