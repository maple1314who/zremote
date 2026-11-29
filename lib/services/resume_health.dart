import 'package:flutter/widgets.dart' show AppLifecycleState;

enum ResumeHealthAction {
  ok,

  reload,

  graceThenReload,
}

abstract final class ResumeHealthPolicy {
  static const Duration quietThreshold = Duration(seconds: 90);

  static const Duration grace = Duration(seconds: 12);

  static const _backgroundStates = <AppLifecycleState>{
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.detached,
  };

  static bool isBackgrounded(AppLifecycleState state) =>
      _backgroundStates.contains(state);

  static const Duration writePathProbeThreshold = Duration(seconds: 30);

  static ResumeHealthAction decide({
    required Duration backgroundFor,
    required bool rendererGone,
    required bool live,
    required Duration sinceWsActivity,
  }) {
    if (rendererGone) return ResumeHealthAction.reload;
    if (backgroundFor < quietThreshold) return ResumeHealthAction.ok;
    final healthy = live && sinceWsActivity < quietThreshold;
    return healthy ? ResumeHealthAction.ok : ResumeHealthAction.graceThenReload;
  }

  /// 回前台健康检查判定「不健康」时的处置。
  ///
  /// 判活走注入钩子发现宿主服务，钩子未就绪时会把「活着的页面」误判为断连；
  /// 页面仍能执行 JS 就不整页重载，交给网页客户端自行重连，避免回前台时
  /// 白屏/重连动画。只有页面真的无响应才重载。
  ///
  /// 两条恢复路径共用本判定：后台 <90s 的写通道探测失败、≥90s 的宽限期到期。
  static bool shouldReloadForDeadPage({required bool pageAlive}) => !pageAlive;
}

enum ResumeSignal {
  none,

  reloadNow,

  armGrace,

  keepGrace,

  verifyWritePath,
}

class ResumeWatch {
  DateTime? _backgroundedAt;
  bool _graceArmed = false;

  bool get graceArmed => _graceArmed;

  void onState(AppLifecycleState next, DateTime now) {
    if (ResumeHealthPolicy.isBackgrounded(next)) _backgroundedAt ??= now;
  }

  ResumeSignal onResumed({
    required DateTime now,
    required bool rendererGone,
    required bool live,
    required Duration sinceWsActivity,
  }) {
    final bgAt = _backgroundedAt;
    _backgroundedAt = null;
    final backgroundFor = bgAt == null ? Duration.zero : now.difference(bgAt);
    switch (ResumeHealthPolicy.decide(
      backgroundFor: backgroundFor,
      rendererGone: rendererGone,
      live: live,
      sinceWsActivity: sinceWsActivity,
    )) {
      case ResumeHealthAction.ok:
        if (_graceArmed) return ResumeSignal.keepGrace;
        return backgroundFor >= ResumeHealthPolicy.writePathProbeThreshold
            ? ResumeSignal.verifyWritePath
            : ResumeSignal.none;
      case ResumeHealthAction.reload:
        _graceArmed = false;
        return ResumeSignal.reloadNow;
      case ResumeHealthAction.graceThenReload:
        _graceArmed = true;
        return ResumeSignal.armGrace;
    }
  }

  void clearGrace() => _graceArmed = false;
}
