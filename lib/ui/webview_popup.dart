import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../l10n/app_localizations.dart';
import '../models/device.dart';
import '../services/webview_profile.dart';
import '../theme.dart';

/// 远控页面 `window.open` 创建的弹窗 WebView。
///
/// 带 `windowId` 创建时插件会消费 WebViewTransport，使 opener 拿到真实
/// window 句柄；页面负责导航，本页只负责渲染与关闭。
class AuthPopupPage extends StatefulWidget {
  const AuthPopupPage({
    super.key,
    required this.device,
    required this.windowId,
    this.initialRequest,
  });

  final RemoteDevice device;
  final int? windowId;
  final URLRequest? initialRequest;

  @override
  State<AuthPopupPage> createState() => _AuthPopupPageState();
}

class _AuthPopupPageState extends State<AuthPopupPage> {
  void _close() {
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final zt = context.zt;
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      backgroundColor: zt.bg,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: _close,
        ),
        title: Text(
          l10n.authPopupTitle,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: zt.textHi,
          ),
        ),
        centerTitle: false,
        backgroundColor: zt.bg,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: zt.hairline),
        ),
      ),
      body: SafeArea(
        top: false,
        child: InAppWebView(
          windowId: widget.windowId,
          initialUrlRequest: widget.initialRequest,
          initialSettings: InAppWebViewSettings(
            javaScriptEnabled: true,
            domStorageEnabled: true,
            transparentBackground: false,
            useHybridComposition: false,
            androidWebProfile: webProfileNameFor(widget.device),
          ),
          onCloseWindow: (_) => _close(),
        ),
      ),
    );
  }
}
