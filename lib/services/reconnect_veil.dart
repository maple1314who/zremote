import '../state/session_status.dart';

/// 页面所处渲染阶段（由注入脚本 `window.__zrPagePhase()` 返回）。
enum WebPagePhase {
  /// HTML 启动壳 / 空 `#root` / `RootStartupLoading`。
  boot,

  /// `MobilePairingPage` 配对/等待确认/「双方授权完成，正在接入工作区…」。
  pairing,

  /// 配对失败页或 Web 启动失败页（需立刻露出真实错误给用户）。
  failed,

  /// 已挂载工作区主界面。
  workspace,
}

WebPagePhase parseWebPagePhase(Object? raw) {
  final value = raw is String ? raw.trim().replaceAll('"', '') : '';
  return switch (value) {
    'workspace' => WebPagePhase.workspace,
    'pairing' => WebPagePhase.pairing,
    'failed' => WebPagePhase.failed,
    _ => WebPagePhase.boot,
  };
}

/// 断连/重载期间的「冻结帧遮罩」纯状态机。
///
/// 目的：LCode 网页端在 WebSocket 断链后会执行 `window.location.reload()`，
/// 刷新期间依次经过底色 → Logo 加载壳 → 「双方授权完成，正在接入工作区…」→ 骨架。
/// 本状态机确保：
/// 1. 仅在本次会话至少成功进入过一次工作区（[hasBeenLive]）后才启用遮罩，
///    首次配对/等待桌面确认阶段永不遮挡用户界面；
/// 2. 遇到终态错误（4002/4003/4004/4005/4006/4007、error 状态或页面失败态）
///    立即撤罩，让用户看到真实失败文案与重试按钮；
/// 3. 恢复为 live 且页面相位确认回到 `workspace` 时才放行撤罩，
///    同时保留超时安全阀与手动关闭入口，杜绝永久卡在旧截图。
class ReconnectVeil {
  ReconnectVeil({
    this.maxHold = const Duration(seconds: 10),
    this.snapshotMinInterval = const Duration(seconds: 4),
  });

  /// 遮罩最长停留时间（防卡死安全阀）。
  final Duration maxHold;

  /// 快照抓取最小节流间隔，避免频繁切前后台/刷帧触发重复截图。
  final Duration snapshotMinInterval;

  bool _hasBeenLive = false;
  bool _visible = false;
  DateTime? _shownAt;
  DateTime? _lastSnapshotAt;

  bool get hasBeenLive => _hasBeenLive;

  bool get visible => _visible;

  DateTime? get shownAt => _shownAt;

  /// 确认已进入工作区后标记曾经连通；未曾连通时永不激活遮罩。
  void markWorkspaceLive() {
    _hasBeenLive = true;
  }

  /// 是否允许抓取一帧「离线前快照」供下次重连遮罩使用。
  bool shouldCaptureSnapshot({
    required bool isLive,
    required DateTime now,
  }) {
    if (!isLive || _visible) return false;
    final last = _lastSnapshotAt;
    if (last != null && now.difference(last) < snapshotMinInterval) {
      return false;
    }
    return true;
  }

  void recordSnapshotCaptured(DateTime now) {
    _lastSnapshotAt = now;
  }

  /// 可恢复断连 / 页面重载 / 渲染进程回收时尝试拉起遮罩。
  /// 返回遮罩显隐是否发生变化。
  bool onRecoverableDisruption(DateTime now) {
    if (!_hasBeenLive) return false;
    final changed = !_visible;
    _visible = true;
    _shownAt ??= now;
    return changed;
  }

  /// 终态错误（鉴权失败、房间停止/失效/过期、设备吊销、页面加载失败）→ 立即撤罩。
  bool onTerminalFailure() => dismiss();

  /// WebView 状态变化同步：error 立即撤罩。
  bool onStatusChanged(SessionStatus status) {
    if (status == SessionStatus.error) return dismiss();
    return false;
  }

  /// 探测页面阶段：
  /// - `failed` → 立即撤罩露出报错；
  /// - `workspace` 且状态已 `live` → 标记连通并撤罩；
  /// - 其余阶段（`boot` / `pairing`）若遮罩开启且未超时则保持遮罩。
  bool onPhaseObserved({
    required WebPagePhase phase,
    required bool isLive,
    required DateTime now,
  }) {
    if (phase == WebPagePhase.failed) {
      return dismiss();
    }
    if (phase == WebPagePhase.workspace && isLive) {
      _hasBeenLive = true;
      return dismiss();
    }
    if (_visible && isExpired(now)) {
      return dismiss();
    }
    return false;
  }

  bool isExpired(DateTime now) {
    final at = _shownAt;
    return _visible && at != null && now.difference(at) >= maxHold;
  }

  /// 手动关闭或超时/终态撤罩。
  bool dismiss() {
    if (!_visible) return false;
    _visible = false;
    _shownAt = null;
    return true;
  }

  /// 更换连接配置（如替换房间链接）时重置历史连通态与遮罩，确保新房间首次配对不被遮挡。
  void resetForNewConnection() {
    _hasBeenLive = false;
    _visible = false;
    _shownAt = null;
    _lastSnapshotAt = null;
  }
}
