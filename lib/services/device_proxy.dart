import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../models/device.dart';
import 'platform_caps.dart';

/// 每设备代理的持久化键：写在 [RemoteDevice.params] 内（本机偏好，
/// 不进入配对链接）。`proxy` 只存 `scheme://host:port`，认证信息分开
/// 存放，避免把密码拼进可展示/可复制的地址。
const String kDeviceProxyParamKey = 'proxy';
const String kDeviceProxyUserParamKey = 'proxyUser';
const String kDeviceProxyPassParamKey = 'proxyPass';

/// iOS 原生代理通道（`ios/Runner/AppDelegate.swift` 注册）。
///
/// iOS 17+ 的 `WKWebsiteDataStore.proxyConfigurations` 是唯一可用的
/// WKWebView 代理入口；插件未暴露，故走应用自带通道。
const MethodChannel kIosWebViewProxyChannel = MethodChannel(
  'zremote/webview_proxy',
);

/// 支持的代理协议及默认端口（端口留空时使用）。
const Map<String, int> kProxySchemeDefaults = {
  'http': 80,
  'https': 443,
  'socks5': 1080,
};

/// 解析后的代理服务器地址（`http` / `https` / `socks5`）。
@immutable
class ProxyEndpoint {
  const ProxyEndpoint({
    required this.scheme,
    required this.host,
    required this.port,
    this.username = '',
    this.password = '',
  });

  final String scheme;
  final String host;
  final int port;
  final String username;
  final String password;

  bool get hasCredentials => username.isNotEmpty;

  /// 不含凭据的规范化地址：落盘、下发给系统 WebView、去重都用它。
  String get url => Uri(scheme: scheme, host: host, port: port).toString();

  /// 展示用地址：有用户名时密码打码。
  String get displayUrl {
    if (!hasCredentials) return url;
    return Uri(
      scheme: scheme,
      userInfo: '${Uri.encodeComponent(username)}:***',
      host: host,
      port: port,
    ).toString();
  }

  /// 分组/去重身份（含凭据）。只在内存里比较，不写日志。
  String get identity => '$scheme|$host|$port|$username|$password';

  static const Set<String> _schemes = {'http', 'https', 'socks5'};

  static int? defaultPortFor(String scheme) => kProxySchemeDefaults[scheme];

  /// 解析 `[scheme://][user[:password]@]host[:port]`。
  ///
  /// 端口可省略：HTTP 80 / HTTPS 443 / SOCKS5 1080。不接受路径、查询、
  /// fragment；带密码时必须同时有用户名。
  static ProxyEndpoint? tryParse(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    if (!text.contains('://')) text = 'http://$text';
    final uri = Uri.tryParse(text);
    if (uri == null) return null;
    var scheme = uri.scheme.toLowerCase();
    if (scheme == 'socks') scheme = 'socks5';
    if (!_schemes.contains(scheme)) return null;
    if (uri.host.isEmpty) return null;
    if (uri.path.isNotEmpty && uri.path != '/') return null;
    if (uri.hasQuery || uri.hasFragment) return null;

    final port = uri.hasPort ? uri.port : defaultPortFor(scheme);
    if (port == null || port < 1 || port > 65535) return null;

    var user = '';
    var pass = '';
    if (uri.userInfo.isNotEmpty) {
      final separator = uri.userInfo.indexOf(':');
      try {
        user = Uri.decodeComponent(
          separator < 0 ? uri.userInfo : uri.userInfo.substring(0, separator),
        );
        pass = separator < 0
            ? ''
            : Uri.decodeComponent(uri.userInfo.substring(separator + 1));
      } catch (_) {
        return null;
      }
    }
    if (user.isEmpty && pass.isNotEmpty) return null;

    return ProxyEndpoint(
      scheme: scheme,
      host: uri.host,
      port: port,
      username: user,
      password: pass,
    );
  }

  /// 表单入口：分字段校验并补默认端口。
  static ProxyEndpoint? tryCreate({
    required String scheme,
    required String host,
    String port = '',
    String username = '',
    String password = '',
  }) {
    final normalizedScheme = scheme.trim().toLowerCase();
    if (!_schemes.contains(normalizedScheme)) return null;

    var normalizedHost = host.trim();
    if (normalizedHost.startsWith('[') && normalizedHost.endsWith(']')) {
      normalizedHost = normalizedHost.substring(1, normalizedHost.length - 1);
    }
    if (normalizedHost.isEmpty) return null;
    if (RegExp(r'[\s/@?#]').hasMatch(normalizedHost)) return null;

    final portText = port.trim();
    final int resolvedPort;
    if (portText.isEmpty) {
      resolvedPort = defaultPortFor(normalizedScheme)!;
    } else {
      final parsed = int.tryParse(portText);
      if (parsed == null || parsed < 1 || parsed > 65535) return null;
      resolvedPort = parsed;
    }

    final user = username.trim();
    if (user.isEmpty && password.isNotEmpty) return null;

    final hostForProbe = normalizedHost.contains(':')
        ? '[$normalizedHost]'
        : normalizedHost;
    if (Uri.tryParse('$normalizedScheme://$hostForProbe:$resolvedPort') ==
        null) {
      return null;
    }
    return ProxyEndpoint(
      scheme: normalizedScheme,
      host: normalizedHost,
      port: resolvedPort,
      username: user,
      password: password,
    );
  }

  ProxyEndpoint withCredentials({
    required String username,
    required String password,
  }) => ProxyEndpoint(
    scheme: scheme,
    host: host,
    port: port,
    username: username,
    password: password,
  );

  @override
  bool operator ==(Object other) =>
      other is ProxyEndpoint &&
      other.scheme == scheme &&
      other.host == host &&
      other.port == port &&
      other.username == username &&
      other.password == password;

  @override
  int get hashCode => Object.hash(scheme, host, port, username, password);

  /// 不输出凭据，避免日志泄露。
  @override
  String toString() => displayUrl;
}

/// 读取设备已保存的代理配置（地址 + 分离存放的认证信息）。
ProxyEndpoint? deviceProxyEndpointOf(RemoteDevice device) {
  final endpoint = ProxyEndpoint.tryParse(
    device.params[kDeviceProxyParamKey] ?? '',
  );
  if (endpoint == null) return null;
  final user = (device.params[kDeviceProxyUserParamKey] ?? '').trim();
  if (user.isEmpty) return endpoint;
  return endpoint.withCredentials(
    username: user,
    password: device.params[kDeviceProxyPassParamKey] ?? '',
  );
}

/// 一个代理服务器及其覆盖的设备域名（多台设备共用同一配置时合并）。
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

  static DeviceProxyPlan fromDevices(
    List<RemoteDevice> devices, {
    String? activeDeviceId,
  }) {
    final byIdentity = <String, DeviceProxyGroup>{};
    final identityOfDevice = <String, String>{};
    for (final device in devices) {
      if (device.unsupported) continue;
      final endpoint = deviceProxyEndpointOf(device);
      if (endpoint == null) continue;
      final host = Uri.tryParse(device.baseUrl)?.host ?? '';
      if (host.isEmpty) continue;
      final key = endpoint.identity;
      final hosts = <String>[...?byIdentity[key]?.hosts];
      if (!hosts.contains(host)) hosts.add(host);
      byIdentity[key] = DeviceProxyGroup(endpoint: endpoint, hosts: hosts);
      identityOfDevice[device.id] = key;
    }
    final groups = List<DeviceProxyGroup>.unmodifiable(byIdentity.values);
    DeviceProxyGroup? androidGroup;
    if (groups.isNotEmpty) {
      final activeKey = activeDeviceId == null
          ? null
          : identityOfDevice[activeDeviceId];
      androidGroup = activeKey == null ? null : byIdentity[activeKey];
      androidGroup ??= groups.reduce(
        (a, b) => a.hosts.length >= b.hosts.length ? a : b,
      );
    }
    return DeviceProxyPlan(groups: groups, androidGroup: androidGroup);
  }

  /// 平台签名：内容相同则跳过重复下发。
  String signatureFor({required bool ios}) {
    String part(DeviceProxyGroup group) =>
        '${group.endpoint.identity}>${group.hosts.join(',')}';
    if (ios) {
      if (groups.isEmpty) return 'direct';
      return groups.map(part).join(';');
    }
    final group = androidGroup;
    return group == null ? 'direct' : part(group);
  }
}

/// Android 的生效组带认证信息时无法下发（androidx.webkit 无凭据入口）。
bool androidProxyAuthUnsupported(DeviceProxyPlan plan) =>
    plan.androidGroup?.endpoint.hasCredentials ?? false;

/// 平台代理后端：把 [DeviceProxyPlan] 下发到系统 WebView。
abstract interface class DeviceProxyBackend {
  Future<bool> isSupported();

  String signatureFor(DeviceProxyPlan plan);

  Future<ProxyApplyResult> apply(DeviceProxyPlan plan);

  Future<void> clear();
}

/// 一次 apply 的附加读数。
@immutable
class ProxyApplyResult {
  const ProxyApplyResult({this.authUnsupported = false});

  /// 计划里带认证信息，但当前平台无法承载（Android WebView）。
  final bool authUnsupported;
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
  Future<ProxyApplyResult> apply(DeviceProxyPlan plan) async {
    final group = plan.androidGroup;
    if (group == null) {
      await clear();
      return const ProxyApplyResult();
    }
    // androidx.webkit 的 ProxyConfig 没有凭据入口：带用户名/密码的代理
    // 在 Android 上无法生效。先清掉旧覆盖，避免静默沿用别的配置。
    if (androidProxyAuthUnsupported(plan)) {
      await clear();
      return const ProxyApplyResult(authUnsupported: true);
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
    return const ProxyApplyResult();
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
  Future<ProxyApplyResult> apply(DeviceProxyPlan plan) async {
    await kIosWebViewProxyChannel.invokeMethod<void>('apply', {
      'configs': [
        for (final group in plan.groups)
          {
            'scheme': group.endpoint.scheme,
            'host': group.endpoint.host,
            'port': group.endpoint.port,
            'domains': group.hosts,
            'username': group.endpoint.username,
            'password': group.endpoint.password,
          },
      ],
    });
    return const ProxyApplyResult();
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
  Future<ProxyApplyResult> apply(DeviceProxyPlan plan) async =>
      const ProxyApplyResult();

  @override
  Future<void> clear() async {}
}

/// 一次代理下发的读数（供设置页提示，不影响设备列表落盘）。
@immutable
class ProxySyncResult {
  const ProxySyncResult({
    required this.supported,
    required this.applied,
    this.authUnsupported = false,
    this.error,
  });

  /// 当前平台是否支持 WebView 代理。
  final bool supported;

  /// 本次是否真的改动了系统代理配置。
  final bool applied;

  /// 代理带认证，但当前平台无法承载（Android WebView）。
  final bool authUnsupported;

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
  bool _lastAuthUnsupported = false;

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
      return ProxySyncResult(
        supported: true,
        applied: false,
        authUnsupported: _lastAuthUnsupported,
      );
    }
    try {
      ProxyApplyResult outcome;
      if (plan.isEmpty) {
        await _backend.clear();
        outcome = const ProxyApplyResult();
      } else {
        outcome = await _backend.apply(plan);
      }
      _lastSignature = signature;
      _lastAuthUnsupported = outcome.authUnsupported;
      return ProxySyncResult(
        supported: true,
        applied: true,
        authUnsupported: outcome.authUnsupported,
      );
    } catch (e) {
      debugPrint('[device-proxy] apply failed: $e');
      return ProxySyncResult(supported: true, applied: false, error: '$e');
    }
  }
}
