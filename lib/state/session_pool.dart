import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/device.dart';
import '../services/device_proxy.dart';
import '../services/device_store.dart';
import 'behavior.dart';

class DeviceListNotifier extends Notifier<List<RemoteDevice>> {
  @override
  List<RemoteDevice> build() {
    _load();
    return [];
  }

  Future<void> _load() async {
    final devices = await DeviceStore.instance.loadAll();
    // 先下发代理再发布列表：会话页在列表更新后才创建 WebView。
    await _syncProxy(devices);
    state = devices;
  }

  Future<void> add(RemoteDevice device) async {
    final next = [...state, device];
    await DeviceStore.instance.add(device);
    await _syncProxy(next);
    state = next;
  }

  Future<void> rename(String id, String label) async {
    RemoteDevice? target;
    for (final d in state) {
      if (d.id == id) {
        target = d;
        break;
      }
    }
    if (target == null || label.trim().isEmpty) return;
    final updated = target.copyWith(label: label.trim());
    await DeviceStore.instance.update(updated);
    state = [
      for (final d in state)
        if (d.id == id) updated else d,
    ];
  }

  /// P4-2 置顶：params key `pinned`='1' + 移到列表头（落盘=设备 JSON +
  /// 顺序索引）；取消置顶只清键不挪位。
  static const kPinnedParamKey = 'pinned';

  bool isPinned(RemoteDevice device) => device.params[kPinnedParamKey] == '1';

  Future<void> setPinned(String id, bool pinned) async {
    RemoteDevice? target;
    for (final d in state) {
      if (d.id == id) {
        target = d;
        break;
      }
    }
    if (target == null) return;
    if (isPinned(target) == pinned) return;
    // 挪位前先记住当前 activeTab 指向的设备 id（挪位后按 id 跟随修正）。
    final activeId = _activeDeviceId();
    final params = Map.of(target.params);
    if (pinned) {
      params[kPinnedParamKey] = '1';
    } else {
      params.remove(kPinnedParamKey);
    }
    final updated = RemoteDevice(
      id: target.id,
      baseUrl: target.baseUrl,
      roomId: target.roomId,
      capability: target.capability,
      params: params,
      label: target.label,
      createdAt: target.createdAt,
      unsupported: target.unsupported,
    );
    await DeviceStore.instance.update(updated);
    var next = [
      for (final d in state)
        if (d.id == id) updated else d,
    ];
    if (pinned) {
      // 置顶 = 移到列表头（remove-then-insert）。
      next.remove(updated);
      next.insert(0, updated);
    }
    await DeviceStore.instance.saveOrder([for (final d in next) d.id]);
    state = next;
    if (activeId != null) {
      final i = next.indexWhere((d) => d.id == activeId);
      if (i >= 0 && ref.read(activeTabProvider) != i) {
        ref.read(activeTabProvider.notifier).set(i);
      }
    }
  }

  String? _activeDeviceId() {
    final active = ref.read(activeTabProvider);
    final list = state;
    return active < list.length ? list[active].id : null;
  }

  /// P3-1 每设备通知覆盖：params key `notifyOverride`（on/off/inherit）。
  static const kNotifyOverrideParamKey = 'notifyOverride';

  Future<void> setNotifyOverride(String id, String override) async {
    RemoteDevice? target;
    for (final d in state) {
      if (d.id == id) {
        target = d;
        break;
      }
    }
    if (target == null) return;
    if (const ['on', 'off', 'inherit'].contains(override) == false) return;
    if (target.params[kNotifyOverrideParamKey] == override ||
        (override == 'inherit' &&
            !target.params.containsKey(kNotifyOverrideParamKey))) {
      return;
    }
    final params = Map.of(target.params);
    if (override == 'inherit') {
      params.remove(kNotifyOverrideParamKey);
    } else {
      params[kNotifyOverrideParamKey] = override;
    }
    final updated = RemoteDevice(
      id: target.id,
      baseUrl: target.baseUrl,
      roomId: target.roomId,
      capability: target.capability,
      params: params,
      label: target.label,
      createdAt: target.createdAt,
      unsupported: target.unsupported,
    );
    await DeviceStore.instance.update(updated);
    state = [
      for (final d in state)
        if (d.id == id) updated else d,
    ];
  }

  Future<void> remove(String id) async {
    await DeviceStore.instance.remove(id);
    final next = state.where((d) => d.id != id).toList();
    await _syncProxy(next);
    state = next;
  }

  Future<void> reorder(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= state.length) return;
    if (oldIndex < newIndex) newIndex -= 1;
    if (newIndex < 0 || newIndex >= state.length) return;
    if (oldIndex == newIndex) return;

    final active = ref.read(activeTabProvider);
    final activeId = active < state.length ? state[active].id : null;

    final reordered = [...state]..removeAt(oldIndex);
    final moved = state[oldIndex];
    reordered.insert(newIndex, moved);

    await DeviceStore.instance
        .saveOrder([for (final d in reordered) d.id]);
    state = reordered;

    if (activeId != null) {
      final i = reordered.indexWhere((d) => d.id == activeId);
      if (i >= 0 && ref.read(activeTabProvider) != i) {
        ref.read(activeTabProvider.notifier).set(i);
      }
    }
  }

  Future<void> replaceLink(String id, RemoteDevice parsed) async {
    RemoteDevice? target;
    for (final d in state) {
      if (d.id == id) {
        target = d;
        break;
      }
    }
    if (target == null) return;
    // 换链接只更新连接信息，本机偏好（含代理与认证）必须保留。
    final proxy = target.params[kDeviceProxyParamKey];
    final proxyUser = target.params[kDeviceProxyUserParamKey];
    final proxyPass = target.params[kDeviceProxyPassParamKey];
    final updated = RemoteDevice(
      id: target.id,
      baseUrl: parsed.baseUrl,
      roomId: parsed.roomId,
      capability: parsed.capability,
      params: <String, String>{
        ...parsed.params,
        if (proxy != null && proxy.isNotEmpty) kDeviceProxyParamKey: proxy,
        if (proxyUser != null && proxyUser.isNotEmpty)
          kDeviceProxyUserParamKey: proxyUser,
        if (proxyPass != null && proxyPass.isNotEmpty)
          kDeviceProxyPassParamKey: proxyPass,
      },
      label: target.label.isNotEmpty ? target.label : parsed.label,
      createdAt: target.createdAt,
    );
    await DeviceStore.instance.update(updated);
    final next = [
      for (final d in state)
        if (d.id == id) updated else d,
    ];
    // baseUrl 可能变化，代理的域名匹配需要重算。
    await _syncProxy(next);
    state = next;
  }

  /// 设置/清除单个设备的代理（null = 直连）。设备不存在返回 null。
  Future<ProxySyncResult?> setProxy(String id, ProxyEndpoint? endpoint) async {
    RemoteDevice? target;
    for (final d in state) {
      if (d.id == id) {
        target = d;
        break;
      }
    }
    if (target == null) return null;

    final params = Map<String, String>.of(target.params);
    if (endpoint == null) {
      params.remove(kDeviceProxyParamKey);
      params.remove(kDeviceProxyUserParamKey);
      params.remove(kDeviceProxyPassParamKey);
    } else {
      params[kDeviceProxyParamKey] = endpoint.url;
      if (endpoint.hasCredentials) {
        params[kDeviceProxyUserParamKey] = endpoint.username;
        params[kDeviceProxyPassParamKey] = endpoint.password;
      } else {
        params.remove(kDeviceProxyUserParamKey);
        params.remove(kDeviceProxyPassParamKey);
      }
    }
    final updated = RemoteDevice(
      id: target.id,
      baseUrl: target.baseUrl,
      roomId: target.roomId,
      capability: target.capability,
      params: params,
      label: target.label,
      createdAt: target.createdAt,
      unsupported: target.unsupported,
    );
    await DeviceStore.instance.update(updated);
    final next = [
      for (final d in state)
        if (d.id == id) updated else d,
    ];
    // 先下发代理再发布列表：SessionView 的 didUpdateWidget 因 params 变化
    // 触发重载，重载时系统代理已生效。
    final result = await _syncProxy(next);
    state = next;
    return result;
  }

  /// 下发代理配置；失败只记日志，不阻断设备列表更新。
  Future<ProxySyncResult> _syncProxy(
    List<RemoteDevice> devices, {
    String? activeDeviceId,
  }) async {
    final activeId = activeDeviceId ?? _activeDeviceIdOf(devices);
    try {
      return await DeviceProxyService.instance.sync(
        devices,
        activeDeviceId: activeId,
      );
    } catch (e) {
      debugPrint('[device-proxy] sync failed: $e');
      return const ProxySyncResult(supported: false, applied: false);
    }
  }

  String? _activeDeviceIdOf(List<RemoteDevice> devices) {
    final index = ref.read(activeTabProvider);
    return index >= 0 && index < devices.length ? devices[index].id : null;
  }
}

final deviceListProvider =
    NotifierProvider<DeviceListNotifier, List<RemoteDevice>>(
      DeviceListNotifier.new,
    );

class ActiveTabNotifier extends Notifier<int> {
  bool _restoreDone = false;

  bool _jumpedBeforeRestore = false;

  @override
  int build() => 0;

  void set(int index) {
    final count = ref.read(deviceListProvider).length;
    if (index < 0 || index > count) return;
    state = index;
    if (index < count) {
      _jumpedBeforeRestore = true;
      unawaited(
        DeviceStore.instance.setLastDeviceId(
          ref.read(deviceListProvider)[index].id,
        ).catchError((e) {
          debugPrint('[ZR] lastDevice 落盘失败: $e');
        }),
      );
    }
  }

  Future<void> restoreLast() async {
    if (_restoreDone || _jumpedBeforeRestore) return;
    _restoreDone = true;
    // P3-4 启动恢复策略：lastDevice（现状）/first/none。
    final policy = (await DeviceStore.instance.behaviorPrefs()).restorePolicy;
    if (_jumpedBeforeRestore) return;
    if (policy == ZrRestorePolicy.none) return;
    if (policy == ZrRestorePolicy.first) {
      if (ref.read(deviceListProvider).isNotEmpty) state = 0;
      return;
    }
    final id = await DeviceStore.instance.lastDeviceId();
    if (_jumpedBeforeRestore) return;
    if (id == null) return;
    final index = ref.read(deviceListProvider).indexWhere((d) => d.id == id);
    if (index >= 0) state = index;
  }

  void clampTo(int childCount) {
    if (state >= childCount) state = childCount - 1;
    if (state < 0) state = 0;
  }
}

final activeTabProvider = NotifierProvider<ActiveTabNotifier, int>(
  ActiveTabNotifier.new,
);

class BiometricNotifier extends Notifier<bool> {
  BiometricNotifier({this.initial = false});

  final bool initial;

  @override
  bool build() {
    _load();
    return initial;
  }

  Future<void> _load() async {
    state = await DeviceStore.instance.biometricEnabled();
  }

  Future<void> set(bool value) async {
    await DeviceStore.instance.setBiometricEnabled(value);
    state = value;
  }
}

final biometricProvider = NotifierProvider<BiometricNotifier, bool>(
  BiometricNotifier.new,
);

/// 自动锁定延时（P3-8，秒；0=立即）。BiometricGate relockAfter 的数据源。
class RelockDelayNotifier extends Notifier<int> {
  RelockDelayNotifier({this.initial = 10});

  final int initial;

  @override
  int build() {
    _load();
    return initial;
  }

  Future<void> _load() async {
    state = await DeviceStore.instance.relockDelaySeconds();
  }

  Future<void> set(int seconds) async {
    if (!DeviceStore.kRelockChoices.contains(seconds)) return;
    await DeviceStore.instance.setRelockDelaySeconds(seconds);
    state = seconds;
  }
}

final relockDelayProvider = NotifierProvider<RelockDelayNotifier, int>(
  RelockDelayNotifier.new,
);
