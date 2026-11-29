import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'update_checker.dart';

/// 启动时的静默更新检查（24h 节流）。
///
/// iOS 不允许应用内自装更新，这里只负责发现新版本并通过
/// [prompt] 把信息交给 UI；实际更新走 AltStore/SideStore 更新源
/// 或用户自己的签名工具。
class UpdateAutoCheck {
  UpdateAutoCheck._();

  static final UpdateAutoCheck instance = UpdateAutoCheck._();

  static const _lastCheckKey = 'lremote.update.lastCheckMs';
  static const _interval = Duration(hours: 24);

  final ValueNotifier<UpdateInfo?> prompt = ValueNotifier<UpdateInfo?>(null);

  bool _running = false;

  /// 测试注入点；生产为 null。
  @visibleForTesting
  UpdateChecker Function({required String currentVersion})? checkerFactory;

  @visibleForTesting
  Future<SharedPreferences> Function()? prefsFactory;

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  Future<void> checkOnStartup() async {
    if (_running) return;
    _running = true;
    try {
      final prefs =
          await (prefsFactory?.call() ?? SharedPreferences.getInstance());
      final nowMs = now().millisecondsSinceEpoch;
      final last = prefs.getInt(_lastCheckKey) ?? 0;
      if (last > 0 && nowMs - last < _interval.inMilliseconds) return;
      final info = await PackageInfo.fromPlatform();
      final checker =
          checkerFactory?.call(currentVersion: info.version) ??
          UpdateChecker(currentVersion: info.version);
      final result = await checker.checkLatest();
      if (result.isUpdateAvailable && result.update != null) {
        await prefs.setInt(_lastCheckKey, nowMs);
        prompt.value = result.update;
      } else if (result.isUpToDate) {
        await prefs.setInt(_lastCheckKey, nowMs);
      }
      // 失败（离线/限流）不落时间戳：下次启动再试。
    } catch (_) {
      // 启动检查必须静默失败，不阻塞首屏。
    } finally {
      _running = false;
    }
  }
}
