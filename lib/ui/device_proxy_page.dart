import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_localizations.dart';
import '../models/device.dart';
import '../models/device_label.dart';
import '../services/device_proxy.dart';
import '../services/platform_caps.dart';
import '../state/proxy.dart';
import '../state/session_pool.dart';
import '../theme.dart';
import 'haptics.dart';
import 'section_label.dart';

/// 设备代理设置页（设置 → 网络代理 → 设备代理）。
///
/// 每台绑定设备独立保存一个代理配置；下发能力见 [DeviceProxyService]。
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
    final authConfigured = devices.any(
      (d) => deviceProxyEndpointOf(d)?.hasCredentials ?? false,
    );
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
            if (PlatformCaps.isAndroid && authConfigured) ...[
              const SizedBox(height: 12),
              _UnsupportedBanner(text: l10n.deviceProxyAuthAndroidUnsupported),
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
    final endpoint = deviceProxyEndpointOf(device);
    final broken = raw.isNotEmpty && endpoint == null;
    final authPending =
        PlatformCaps.isAndroid && (endpoint?.hasCredentials ?? false);
    final warn = broken || authPending;
    var subtitle = raw.isEmpty
        ? l10n.deviceProxyDirect
        : (endpoint?.displayUrl ?? l10n.deviceProxyInvalidStored);
    if (authPending) {
      subtitle = '$subtitle · ${l10n.deviceProxyAuthShort}';
    }
    final color = warn ? zt.warn : zt.accent;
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
                warn ? Icons.error_outline : Icons.vpn_lock_outlined,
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
                      color: warn ? zt.warn : zt.textLo,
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
    final raw = (device.params[kDeviceProxyParamKey] ?? '').trim();
    final result = await showDialog<_ProxyEditResult>(
      context: context,
      builder: (_) => _ProxyEditDialog(
        deviceName: device.displayName(l10n),
        initial: deviceProxyEndpointOf(device),
        canClear: raw.isNotEmpty,
      ),
    );
    if (result == null || !context.mounted) return;
    final sync = await ref
        .read(deviceListProvider.notifier)
        .setProxy(device.id, result.endpoint);
    if (!context.mounted || sync == null) return;
    final messenger = ScaffoldMessenger.of(context);
    if (!sync.supported) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.deviceProxySavedUnsupported)),
      );
      return;
    }
    if (sync.authUnsupported) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.deviceProxySavedAuthUnsupported)),
      );
      return;
    }
    if (sync.error != null) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.deviceProxyApplyFailed)),
      );
      return;
    }
    ZrHaptics.success();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result.endpoint == null
              ? l10n.deviceProxyCleared
              : l10n.deviceProxySaved,
        ),
      ),
    );
  }
}

class _ProxyEditResult {
  const _ProxyEditResult(this.endpoint);

  final ProxyEndpoint? endpoint;
}

class _ProxyEditDialog extends StatefulWidget {
  const _ProxyEditDialog({
    required this.deviceName,
    this.initial,
    this.canClear = false,
  });

  final String deviceName;
  final ProxyEndpoint? initial;
  final bool canClear;

  @override
  State<_ProxyEditDialog> createState() => _ProxyEditDialogState();
}

class _ProxyEditDialogState extends State<_ProxyEditDialog> {
  late String _scheme = widget.initial?.scheme ?? 'http';
  late final TextEditingController _host = TextEditingController(
    text: widget.initial?.host ?? '',
  );
  late final TextEditingController _port = TextEditingController(
    text: widget.initial?.port.toString() ?? '',
  );
  late final TextEditingController _user = TextEditingController(
    text: widget.initial?.username ?? '',
  );
  late final TextEditingController _pass = TextEditingController(
    text: widget.initial?.password ?? '',
  );
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }

  void _save() {
    final l10n = AppLocalizations.of(context)!;
    final endpoint = ProxyEndpoint.tryCreate(
      scheme: _scheme,
      host: _host.text,
      port: _port.text,
      username: _user.text,
      password: _pass.text,
    );
    if (endpoint == null) {
      final portText = _port.text.trim();
      final port = int.tryParse(portText);
      final portInvalid =
          portText.isNotEmpty && (port == null || port < 1 || port > 65535);
      setState(() {
        _error = _host.text.trim().isEmpty
            ? l10n.deviceProxyHostRequired
            : (portInvalid
                  ? l10n.deviceProxyPortInvalid
                  : l10n.deviceProxyInvalid);
      });
      return;
    }
    Navigator.pop(context, _ProxyEditResult(endpoint));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final zt = context.zt;
    return AlertDialog(
      title: Text(widget.deviceName),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  l10n.deviceProxyScheme,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: zt.textLo,
                  ),
                ),
                const Spacer(),
                DropdownButton<String>(
                  key: const Key('device-proxy-scheme'),
                  value: _scheme,
                  isDense: true,
                  items: [
                    for (final scheme in kProxySchemeDefaults.keys)
                      DropdownMenuItem(
                        value: scheme,
                        child: Text(scheme.toUpperCase()),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      _scheme = value;
                      _error = null;
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('device-proxy-host'),
              controller: _host,
              autofocus: true,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              style: zrMono(fontSize: 13, weight: FontWeight.w400),
              decoration: InputDecoration(
                labelText: l10n.deviceProxyHost,
                hintText: '127.0.0.1',
              ),
              onChanged: (_) => _clearError(),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('device-proxy-port'),
              controller: _port,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: zrMono(fontSize: 13, weight: FontWeight.w400),
              decoration: InputDecoration(
                labelText: l10n.deviceProxyPort,
                hintText: '${ProxyEndpoint.defaultPortFor(_scheme)}',
                helperText: l10n.deviceProxyPortHint,
                helperMaxLines: 2,
              ),
              onChanged: (_) => _clearError(),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('device-proxy-user'),
              controller: _user,
              autocorrect: false,
              enableSuggestions: false,
              style: zrMono(fontSize: 13, weight: FontWeight.w400),
              decoration: InputDecoration(labelText: l10n.deviceProxyUsername),
              onChanged: (_) => _clearError(),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('device-proxy-pass'),
              controller: _pass,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              style: zrMono(fontSize: 13, weight: FontWeight.w400),
              decoration: InputDecoration(
                labelText: l10n.deviceProxyPassword,
                suffixIcon: IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _obscure = !_obscure),
                  icon: Icon(
                    _obscure ? Icons.visibility_off : Icons.visibility,
                    size: 18,
                    color: zt.textTertiary,
                  ),
                ),
              ),
              onChanged: (_) => _clearError(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(
                  fontSize: 11.5,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (widget.canClear)
          TextButton(
            key: const Key('device-proxy-clear'),
            onPressed: () =>
                Navigator.pop(context, const _ProxyEditResult(null)),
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
