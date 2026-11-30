import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/device_proxy.dart';

/// 当前平台是否支持 WebView 代理（Android WebView / iOS 17+）。
///
/// 设置页用它决定是否显示「当前平台不支持」提示；设备列表与编辑入口
/// 仍然可达，避免空库或平台切换时入口消失。
final deviceProxySupportedProvider = FutureProvider<bool>(
  (ref) => DeviceProxyService.instance.isSupported(),
);

/// 代理下发后需要重载的会话（设备 id → 递增序号）。
///
/// 由 `AppShell` 在 Android 多代理切换时投递，`SessionView` 命中后消费
/// 并重载；设备参数变化（Settings 编辑代理）走 `didUpdateWidget` 的既有
/// 重载路径，不经过这里。
class ProxyReloadRequestNotifier extends Notifier<Map<String, int>> {
  int _seq = 0;

  @override
  Map<String, int> build() => const <String, int>{};

  void request(String deviceId) {
    state = {...state, deviceId: ++_seq};
  }

  void consume(String deviceId) {
    if (!state.containsKey(deviceId)) return;
    state = Map<String, int>.of(state)..remove(deviceId);
  }
}

final proxyReloadRequestProvider =
    NotifierProvider<ProxyReloadRequestNotifier, Map<String, int>>(
      ProxyReloadRequestNotifier.new,
    );
