import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../models/device.dart';
import 'platform_caps.dart';

/// 每设备代理的持久化键：写在 [RemoteDevice.params] 内（本机偏好，
/// 不进入配对链接）；值为规范化后的 `scheme://host:port`。
const String kDeviceProxyParamKey = 'proxy';

/// iOS 原生代理通道（`ios/Runner/AppDelegate.swift` 注册）。
///
/// iOS 17+ 的 `WKWebsiteDataStore.proxyConfigurations` 是唯一可用的
/// WKWebView 代理入口；插件未暴露，故走应用自带通道。
const MethodChannel kIosWebViewProxyChannel = MethodChannel(
  'zremote/webview_proxy',
);

/// 解析后的代理服务器地址（`http` / `https` / `socks5`）。
@immutable
class ProxyEndpoint {
  const ProxyEndpoint({
    required this.scheme,
    required this.host,
    required this.port,
  });

  final String scheme;
  final String host;
  final int port;

  bool get isSocks => scheme == 'socks5';

  /// 规范化地址：落盘、下发、去重都用它。
  String get url => Uri(scheme: scheme, host: host, port: port).toString();

  static const Set<String> _schemes = {'http', 'https', 'socks5'};

  /// 接受 `host:port`、`http(s)://host:port`、`socks5://host:port`；
  /// 不接受路径/查询/用户信息（系统 WebView 代理不支持代理认证）。
  static ProxyEndpoint? tryParse(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    if (!text.contains('://')) text = 'http://$text';
    final uri = Uri.tryParse(text);
    if (uri == null) return null;
    var scheme = uri.scheme.toLowerCase();
    if (scheme == 'socks') scheme = 'socks5';
    if (!_schemes.contains(scheme)) return null;
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    if (!uri.hasPort || uri.port < 1 || uri.port > 65535) return null;
    if (uri.path.isNotEmpty && uri.path != '/') return null;
    if (uri.hasQuery || uri.hasFragment) return null;
    return ProxyEndpoint(scheme: scheme, host: uri.host, port: uri.port);
  }

  @override
  bool operator ==(Object other) =>
      other is ProxyEndpoint &&
      other.scheme == scheme &&
      other.host == host &&
      other.port == port;

  @override
  int get hashCode => Object.hash(scheme, host, port);

  @override
  String toString() => url;
}

/// 一个代理服务器及其覆盖的设备域名（多台设备共用同一代理时合并）。
@immutable
class DeviceProxyGroup {
  const DeviceProxyGroup({required this.endpoint, required this.hosts});

  final ProxyEndpoint endpoint;
  final List<String> hosts;
}

/// 由设备列表算出的生效计划。
///
/// - iOS 17+ 一次可下发多个代理配置（各自带 `matchDomains`），[groups]
///   全部生效，因此不同设备可用不同代理服务器；
/// - Android WebView 的代理覆盖是进程级的，一次只能指向一个服务器：
///   优先当前会话所在组，否则取域名最多的组。
@immutable
class DeviceProxyPlan {
  const DeviceProxyPlan({required this.groups, required this.androidGroup});

  final List<DeviceProxyGroup> groups;
  final DeviceProxyGroup? androidGroup;

  bool get isEmpty => groups.isEmpty;

  /// 代理变更后是否需要让会话重载（用于 UI 提示，不参与判定）。
  static DeviceProxyPlan fromDevices(
    List<RemoteDevice> devices, {
    String? activeDeviceId,
  }) {
    final byEndpoint = <String, DeviceProxyGroup>{};
    final endpointOfDevice = <String, String>{};
    for (final device in devices) {
      if (device.unsupported) continue;
      final endpoint = ProxyEndpoint.tryParse(
        device.params[kDeviceProxyParamKey] ?? '',
      );
      if (endpoint == null) continue;
      final host = Uri.tryParse(device.baseUrl)?.host ?? '';
      if (host.isEmpty) continue;
      final key = endpoint.url;
      final hosts = <String>[...?byEndpoint[key]?.hosts];
      if (!hosts.contains(host)) hosts.add(host);
      byEndpoint[key] = DeviceProxyGroup(endpoint: endpoint, hosts: hosts);
      endpointOfDevice[device.id] = key;
    }
    final groups = List<DeviceProxyGroup>.unmodifiable(byEndpoint.values);
    DeviceProxyGroup? androidGroup;
    if (groups.isNotEmpty) {
      final activeKey = activeDeviceId == null
          ? null
          : endpointOfDevice[activeDeviceId];
      androidGroup = activeKey == null ? null : byEndpoint[activeKey];
      androidGroup ??= groups.reduce(
        (a, b) => a.hosts.length >= b.hosts.length ? a : b,
      );
    }
    return DeviceProxyPlan(groups: groups, androidGroup: androidGroup);
  }

  /// 平台签名：内容相同则跳过重复下发。
  String signatureFor({required bool ios}) {
    if (ios) {
      if (groups.isEmpty) return 'direct';
      return groups
          .map((g) => '${g.endpoint.url}>${g.hosts.join(',')}')
          .join(';');
    }
    final group = androidGroup;
    if (group == null) return 'direct';
    return '${group.endpoint.url}>${group.hosts.join(',')}';
  }
}

/// 平台代理后端：把 [DeviceProxyPlan] 下发到系统 WebView。
abstract interface class DeviceProxyBackend {
  Future<bool> isSupported();

  String signatureFor(DeviceProxyPlan plan);

  Future<void> apply(DeviceProxyPlan plan);

  Future<void> clear();
}

/// Android：androidx.webkit ProxyController（进程级代理覆盖）。
class AndroidDeviceProxyBackend implements DeviceProxyBackend {
  bool? _supported;
  bool? _reverseSupported;

  @override
  Future<bool> isSupported() async {
    final cached = _supported;
    if (cached != null) return cached;
    try {
      final supported = await WebViewFeature.isFeatureSupported(
        WebViewFeature.PROXY_OVERRIDE,
      );
      _supported = supported;
      return supported;
    } catch (e) {
      // 探测失败不缓存：插件/WebView 就绪后下一次同步可重试。
      debugPrint('[device-proxy] PROXY_OVERRIDE probe failed: $e');
      return false;
    }
  }

  @override
  String signatureFor(DeviceProxyPlan plan) =>
      'android:${plan.signatureFor(ios: false)}';

  @override
  Future<void> apply(DeviceProxyPlan plan) async {
    final group = plan.androidGroup;
    if (group == null) {
      await clear();
      return;
    }
    // 反向 bypass 才能把代理限制在设备域名；旧 WebView 不支持时退化为
    // 全量走代理（代理仍可用，只是波及同进程其它页面）。
    final reverse = await _reverseBypassSupported();
    await ProxyController.instance().setProxyOverride(
      settings: ProxySettings(
        proxyRules: [ProxyRule(url: group.endpoint.url)],
        bypassRules: reverse ? group.hosts : const [],
        reverseBypassEnabled: reverse,
      ),
    );
  }

  Future<bool> _reverseBypassSupported() async {
    final cached = _reverseSupported;
    if (cached != null) return cached;
    try {
      final supported = await WebViewFeature.isFeatureSupported(
        WebViewFeature.PROXY_OVERRIDE_REVERSE_BYPASS,
      );
      _reverseSupported = supported;
      return supported;
    } catch (e) {
      debugPrint('[device-proxy] REVERSE_BYPASS probe failed: $e');
      return false;
    }
  }

  @override
  Future<void> clear() async {
    await ProxyController.instance().clearProxyOverride();
  }
}

/// iOS 17+：`WKWebsiteDataStore.proxyConfigurations`（按域名匹配）。
class IosDeviceProxyBackend implements DeviceProxyBackend {
  bool? _supported;

  @override
  Future<bool> isSupported() async {
    final cached = _supported;
    if (cached != null) return cached;
    try {
      final supported =
          await kIosWebViewProxyChannel.invokeMethod<bool>('isSupported') ??
          false;
      _supported = supported;
      return supported;
    } on MissingPluginException {
      // 通道未注册（启动早期/旧包）：不缓存，允许后续重试。
      return false;
    } catch (e) {
      debugPrint('[device-proxy] iOS channel probe failed: $e');
      return false;
    }
  }

  @override
  String signatureFor(DeviceProxyPlan plan) =>
      'ios:${plan.signatureFor(ios: true)}';

  @override
  Future<void> apply(DeviceProxyPlan plan) async {
    await kIosWebViewProxyChannel.invokeMethod<void>('apply', {
      'configs': [
        for (final group in plan.groups)
          {
            'scheme': group.endpoint.scheme,
            'host': group.endpoint.host,
            'port': group.endpoint.port,
            'domains': group.hosts,
          },
      ],
    });
  }

  @override
  Future<void> clear() async {
    await kIosWebViewProxyChannel.invokeMethod<void>('clear');
  }
}

/// 鸿蒙 / 桌面等无 WebView 代理能力的平台。
class UnsupportedDeviceProxyBackend implements DeviceProxyBackend {
  const UnsupportedDeviceProxyBackend();

  @override
  Future<bool> isSupported() async => false;

  @override
  String signatureFor(DeviceProxyPlan plan) => 'unsupported';

  @override
  Future<void> apply(DeviceProxyPlan plan) async {}

  @override
  Future<void> clear() async {}
}

/// 一次代理下发的读数（供设置页提示，不影响设备列表落盘）。
@immutable
class ProxySyncResult {
  const ProxySyncResult({
    required this.supported,
    required this.applied,
    this.error,
  });

  /// 当前平台是否支持 WebView 代理。
  final bool supported;

  /// 本次是否真的改动了系统代理配置。
  final bool applied;

  /// 下发失败时的原因（已记录日志，UI 只给通用提示）。
  final String? error;

  bool get ok => supported && error == null;
}

/// 每设备代理的应用入口：串行下发，平台签名相同则跳过。
class DeviceProxyService {
  DeviceProxyService({DeviceProxyBackend? backend})
    : _backend = backend ?? _defaultBackend();

  static final DeviceProxyService instance = DeviceProxyService();

  static DeviceProxyBackend _defaultBackend() {
    if (PlatformCaps.isAndroid) return AndroidDeviceProxyBackend();
    if (PlatformCaps.isIOS) return IosDeviceProxyBackend();
    return const UnsupportedDeviceProxyBackend();
  }

  final DeviceProxyBackend _backend;
  Future<void> _queue = Future<void>.value();
  String? _lastSignature;

  Future<bool> isSupported() => _backend.isSupported();

  /// 按当前设备列表同步系统代理。调用方在发布新设备列表**之前** await
  /// 本方法，保证 WebView 创建时已带上正确代理。
  Future<ProxySyncResult> sync(
    List<RemoteDevice> devices, {
    String? activeDeviceId,
  }) {
    final plan = DeviceProxyPlan.fromDevices(
      devices,
      activeDeviceId: activeDeviceId,
    );
    final completer = Completer<ProxySyncResult>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await _applyPlan(plan));
      } catch (e, st) {
        debugPrint('[device-proxy] sync failed: $e\n$st');
        completer.complete(
          ProxySyncResult(supported: false, applied: false, error: '$e'),
        );
      }
    });
    return completer.future;
  }

  Future<ProxySyncResult> _applyPlan(DeviceProxyPlan plan) async {
    final supported = await _backend.isSupported();
    if (!supported) {
      return const ProxySyncResult(supported: false, applied: false);
    }
    final signature = _backend.signatureFor(plan);
    if (signature == _lastSignature) {
      return const ProxySyncResult(supported: true, applied: false);
    }
    try {
      if (plan.isEmpty) {
        await _backend.clear();
      } else {
        await _backend.apply(plan);
      }
      _lastSignature = signature;
      return const ProxySyncResult(supported: true, applied: true);
    } catch (e) {
      debugPrint('[device-proxy] apply failed: $e');
      return ProxySyncResult(supported: true, applied: false, error: '$e');
    }
  }
}
