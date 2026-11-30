import 'dart:async';
import 'dart:convert';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_localizations.dart';
import '../models/device.dart';
import '../services/approval_extractor.dart';
import '../services/background_heartbeat.dart';
import '../services/event_observer.dart';
import '../services/git_overview.dart';
import '../services/link_builder.dart';
import '../services/notifier.dart';
import '../services/notified_event_store.dart';
import '../services/platform_caps.dart';
import '../services/rpc_bridge.dart';
import '../services/rpc_codec.dart';
import '../services/rpc_dispatch.dart';
import '../services/reconnect_veil.dart';
import '../services/resume_health.dart';
import '../services/service_probe.dart';
import '../services/session_jump.dart';
import '../services/task_actions.dart';
import '../services/web_theme.dart';
import '../services/webview_profile.dart';
import '../state/active_session.dart';
import '../state/app_lifecycle.dart';
import '../state/approval_center.dart';
import '../state/automation.dart';
import '../state/event_feed.dart';
import '../state/keepalive.dart';
import '../state/notification_prefs.dart';
import '../state/proxy.dart';
import '../state/resume_reload.dart';
import '../state/service_readiness.dart';
import '../state/session_index.dart';
import '../state/session_pool.dart';
import '../state/session_status.dart';
import '../state/toolbox_nav.dart';
import '../theme.dart';
import '../models/device_label.dart';
import 'assets_page.dart';
import 'automation_page.dart';
import 'desktop_settings_page.dart';
import 'diagnostics_page.dart';
import 'haptics.dart';
import 'model_settings_page.dart';
import 'motion.dart';
import 'session_panel.dart';
import 'sheet_shell.dart';
import 'status_led.dart';
import 'toolbox_sheet.dart';
import 'unread_badge.dart';
import 'usage_page.dart';
import 'webview_popup.dart';

class SessionView extends ConsumerStatefulWidget {
  final RemoteDevice device;

  const SessionView({super.key, required this.device});

  @override
  ConsumerState<SessionView> createState() => _SessionViewState();
}

class _SessionViewState extends ConsumerState<SessionView> {
  InAppWebViewController? _controller;
  bool _loading = true;
  bool _errorShown = false;
  DateTime _lastAutoReload = DateTime.fromMillisecondsSinceEpoch(0);

  SessionStatusNotifier? _statusNotifier;
  EventFeedNotifier? _feedNotifier;
  SessionIndexNotifier? _sessionIndexNotifier;
  ActiveSessionNotifier? _activeSessionNotifier;
  AutomationNotifier? _automationNotifier;
  ServiceReadinessNotifier? _readinessNotifier;
  ApprovalCenterNotifier? _approvalCenterNotifier;
  String? _hostWorkspacePath;

  int _readinessEpoch = 0;

  RpcBridge? _rpcBridge;

  LoopbackDispatchServer? _dispatchServer;
  int? _dispatchPort;

  final ResumeWatch _resumeWatch = ResumeWatch();
  bool _rendererGone = false;
  DateTime _lastWsActivity = DateTime.now();
  Timer? _resumeGrace;

  int _resumeProbeSeq = 0;
  bool _resumeProbeInFlight = false;

  final StateDiffer _stateDiffer = StateDiffer();

  final ReconnectVeil _veil = ReconnectVeil();
  Uint8List? _veilSnapshot;
  bool _capturingSnapshot = false;
  Timer? _veilPhaseTimer;
  Timer? _veilFadeTimer;
  Timer? _veilMaxHoldTimer;

  /// D1 后台保活心跳：后台时按周期用 evaluateJavascript 唤醒注入 JS 的轮询，
  /// 让任务完成事件在后台仍能被观察到并即时弹通知（保活只保进程，不保 JS）。
  final BackgroundHeartbeat _backgroundHeartbeat = BackgroundHeartbeat();
  Timer? _backgroundHeartbeatTimer;

  String? _activeSessionId;

  bool _probeArmed = true;

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  bool? _appliedWebDark;

  /// 自动注入防循环键（「设备 id + 账号 id」）：已注入/已确认有票后记录，
  /// 避免每次 reload 的 onLoadStop 都回读并重复注入（问题二十）。

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _statusNotifier ??= ref.read(sessionStatusProvider.notifier);
    _feedNotifier ??= ref.read(eventFeedProvider.notifier);
    _sessionIndexNotifier ??= ref.read(sessionIndexProvider.notifier);
    _activeSessionNotifier ??= ref.read(activeSessionProvider.notifier);
    _automationNotifier ??= ref.read(automationProvider.notifier);
    _readinessNotifier ??= ref.read(serviceReadinessProvider.notifier);
    _approvalCenterNotifier ??= ref.read(approvalCenterProvider.notifier);
    // dispose 里还要用：ref 在 unmount 时不可用，先缓存（同其余 notifier）。
    _startDispatch();
    _startBackgroundHeartbeat();
  }

  void _startDispatch() {
    if (_dispatchServer != null) return;
    final server = LoopbackDispatchServer();
    _dispatchServer = server;
    server
        .start()
        .then((_) {
          if (!mounted) {
            server.dispose();
            return;
          }
          setState(() => _dispatchPort = server.port);
        })
        .catchError((Object e) {
          debugPrint('[zr-diag] dispatch server bind failed: $e');
        });
  }

  /// D1：启动后台心跳定时器。只在定时器为空时装配；生命周期切换时
  /// 由 [_syncBackgroundHeartbeat] 决定是否处于激活态。
  void _startBackgroundHeartbeat() {
    if (_backgroundHeartbeatTimer != null) return;
    _backgroundHeartbeatTimer = Timer.periodic(
      BackgroundHeartbeatPolicy.interval,
      (_) => _tickBackgroundHeartbeat(),
    );
  }

  /// D1：保活开启/生命周期变化时同步心跳节拍（回前台重置节拍避免连击）。
  void _syncBackgroundHeartbeat() {
    final lifecycle = ref.read(appLifecycleProvider);
    _backgroundHeartbeat.resetOnForeground(lifecycle);
  }

  /// D1：一次后台唤醒——用 evaluateJavascript 调用注入脚本的
  /// __zrKeepAliveTick，触发 zrPollRevive 恢复 JS 轮询与 callHandler 回传。
  void _tickBackgroundHeartbeat() {
    if (!mounted) return;
    final controller = _controller;
    if (controller == null) return;
    final should = _backgroundHeartbeat.consider(
      keepAliveEnabled: ref.read(keepAliveEnabledProvider),
      hasDevices: ref.read(deviceListProvider).isNotEmpty,
      lifecycle: ref.read(appLifecycleProvider),
    );
    if (!should) return;
    debugPrint('[zr-keepalive] bg tick device=${widget.device.id}');
    unawaited(
      controller.evaluateJavascript(
        source: 'window.__zrKeepAliveTick ? window.__zrKeepAliveTick() : "no-tick"',
      ).then((r) => debugPrint('[zr-keepalive] tick result=$r')),
    );
  }

  @override
  void didUpdateWidget(covariant SessionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldDev = oldWidget.device;
    final newDev = widget.device;
    if (oldDev.id == newDev.id &&
        (oldDev.baseUrl != newDev.baseUrl ||
            !mapEquals(oldDev.params, newDev.params))) {
      _cancelVeilTimers();
      _veil.resetForNewConnection();
      _veilSnapshot = null;
      _manualReload();
    }
  }

  void _cancelVeilTimers() {
    _veilPhaseTimer?.cancel();
    _veilPhaseTimer = null;
    _veilFadeTimer?.cancel();
    _veilFadeTimer = null;
    _veilMaxHoldTimer?.cancel();
    _veilMaxHoldTimer = null;
  }

  void _armVeil(String reason) {
    if (!mounted) return;
    final changed = _veil.onRecoverableDisruption(DateTime.now());
    if (!changed && !_veil.visible) return;
    _veilFadeTimer?.cancel();
    _veilFadeTimer = null;
    if (changed) {
      debugPrint('[zr-veil] show reason=$reason hasSnapshot=${_veilSnapshot != null}');
      setState(() {});
    }
    _veilMaxHoldTimer ??= Timer(_veil.maxHold, () {
      _veilMaxHoldTimer = null;
      if (mounted && _veil.visible) {
        debugPrint('[zr-veil] auto-dismiss on maxHold timeout');
        _dismissVeil();
      }
    });
  }

  void _dismissVeil({bool clearSnapshot = false}) {
    _cancelVeilTimers();
    final changed = _veil.dismiss();
    if (clearSnapshot) _veilSnapshot = null;
    if (changed && mounted) {
      debugPrint('[zr-veil] dismiss');
      setState(() {});
    }
  }

  void _scheduleVeilPhaseCheck({
    Duration delay = const Duration(milliseconds: 180),
    int remainingAttempts = 30,
  }) {
    _veilPhaseTimer?.cancel();
    _veilPhaseTimer = Timer(delay, () {
      _veilPhaseTimer = null;
      unawaited(_pollVeilPhase(remainingAttempts: remainingAttempts));
    });
  }

  Future<void> _pollVeilPhase({required int remainingAttempts}) async {
    if (!mounted) return;
    final controller = _controller;
    if (controller == null) return;
    Object? raw;
    try {
      raw = await controller
          .evaluateJavascript(
            source: 'window.__zrPagePhase ? window.__zrPagePhase() : "boot"',
          )
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      raw = null;
    }
    if (!mounted) return;
    final phase = parseWebPagePhase(raw);
    final isLive =
        ref.read(sessionStatusProvider)[widget.device.id] == SessionStatus.live;
    final wasVisible = _veil.visible;
    final wasEverLive = _veil.hasBeenLive;
    final now = DateTime.now();

    if (phase == WebPagePhase.failed) {
      _dismissVeil(clearSnapshot: true);
      return;
    }

    if (phase == WebPagePhase.workspace && isLive) {
      _veil.markWorkspaceLive();
      if (wasVisible) {
        _veilFadeTimer?.cancel();
        _veilFadeTimer = Timer(const Duration(milliseconds: 180), () {
          _veilFadeTimer = null;
          if (!mounted) return;
          if (_veil.onPhaseObserved(
            phase: WebPagePhase.workspace,
            isLive: true,
            now: DateTime.now(),
          )) {
            _cancelVeilTimers();
            debugPrint('[zr-veil] dismiss after workspace ready');
            setState(() {});
          }
          unawaited(_captureVeilSnapshot());
        });
      } else if (!wasEverLive) {
        unawaited(_captureVeilSnapshot());
      }
      return;
    }

    if (_veil.visible && _veil.isExpired(now)) {
      _dismissVeil();
      return;
    }

    if (remainingAttempts > 1 && (_veil.visible || (isLive && !_veil.hasBeenLive))) {
      _scheduleVeilPhaseCheck(
        delay: const Duration(milliseconds: 220),
        remainingAttempts: remainingAttempts - 1,
      );
    }
  }

  Future<void> _captureVeilSnapshot() async {
    if (!mounted || _capturingSnapshot) return;
    final controller = _controller;
    if (controller == null) return;
    final isLive =
        ref.read(sessionStatusProvider)[widget.device.id] == SessionStatus.live;
    final now = DateTime.now();
    if (!_veil.shouldCaptureSnapshot(isLive: isLive, now: now)) return;
    _capturingSnapshot = true;
    try {
      final bytes = await controller
          .takeScreenshot(
            screenshotConfiguration: ScreenshotConfiguration(
              compressFormat: CompressFormat.JPEG,
              quality: 80,
              afterScreenUpdates: false,
            ),
          )
          .timeout(const Duration(milliseconds: 900));
      if (mounted && bytes != null && bytes.isNotEmpty) {
        _veilSnapshot = bytes;
        _veil.recordSnapshotCaptured(DateTime.now());
      }
    } catch (_) {
    } finally {
      _capturingSnapshot = false;
    }
  }

  void _pingDataWs() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    unawaited(
      controller
          .evaluateJavascript(
            source: 'window.__zrPingDataWs ? window.__zrPingDataWs() : "none"',
          )
          .catchError((Object _) => null),
    );
  }

  void _onBecameLive() {
    if (_probeArmed) {
      _probeArmed = false;
      unawaited(_runServiceProbe());
    }
    if (_veil.visible) {
      _scheduleVeilPhaseCheck();
    } else if (!_veil.hasBeenLive) {
      _scheduleVeilPhaseCheck(delay: const Duration(milliseconds: 220));
    }
  }

  void _onRendererTerminated(String source) {
    debugPrint('[zr-resume] renderer terminated source=$source');
    _rendererGone = true;
    if (!mounted) return;
    _armVeil(source);
    if (ref.read(appLifecycleProvider) == AppLifecycleState.resumed) {
      _rendererGone = false;
      _manualReload(source);
    }
  }

  void _report(SessionStatus status) =>
      _statusNotifier?.report(widget.device.id, status);

  void _reportServiceReadiness(ServiceReadiness readiness) {
    if (!mounted) return;
    _readinessNotifier?.report(widget.device.id, readiness);
  }

  void _onWsEvent(String body) {
    if (!mounted) return;
    _lastWsActivity = DateTime.now();
    try {
      final event = jsonDecode(body);
      if (event is Map<String, dynamic>) {
        final status = RelayLedPolicy.onWsEvent(event);
        if (event['s'] == 'closed') {
          debugPrint('[zr-resume] ws closed r=${event['r']} -> $status');
        }
        if (status != null) {
          _report(status);
          if (status == SessionStatus.live) {
            _onBecameLive();
          } else if (status == SessionStatus.error) {
            _dismissVeil(clearSnapshot: true);
          } else if (event['s'] == 'closed') {
            _armVeil('ws-closed');
          }
        }
      }
    } catch (_) {}
  }

  void _onAppResume() {
    final now = DateTime.now();
    final status = ref.read(sessionStatusProvider)[widget.device.id];
    final wsIdle = now.difference(_lastWsActivity);
    final signal = _resumeWatch.onResumed(
      now: now,
      rendererGone: _rendererGone,
      live: status == SessionStatus.live,
      sinceWsActivity: wsIdle,
    );
    debugPrint(
      '[zr-resume] check rendererGone=$_rendererGone status=$status '
      'wsIdle=${wsIdle.inSeconds}s -> $signal',
    );
    switch (signal) {
      case ResumeSignal.none:
      case ResumeSignal.keepGrace:
        break;
      case ResumeSignal.verifyWritePath:
        unawaited(_verifyWritePath());
      case ResumeSignal.reloadNow:
        _rendererGone = false;
        _manualReload('resume-renderer-gone');
      case ResumeSignal.armGrace:
        unawaited(_verifyWritePath());
        _resumeGrace?.cancel();
        _resumeGrace = Timer(ResumeHealthPolicy.grace, () {
          _resumeGrace = null;
          _resumeWatch.clearGrace();
          if (!mounted) return;
          final nowStatus = ref.read(sessionStatusProvider)[widget.device.id];
          final healthy =
              nowStatus == SessionStatus.live &&
              DateTime.now().difference(_lastWsActivity) <
                  ResumeHealthPolicy.quietThreshold;
          debugPrint(
            '[zr-resume] grace end status=$nowStatus '
            'wsIdle=${DateTime.now().difference(_lastWsActivity).inSeconds}s '
            'healthy=$healthy',
          );
          if (!healthy) {
            // 与写通道探测失败同口径：页面还活着就不重载。
            unawaited(_reloadIfPageDead('resume-grace-expired'));
          } else if (!_resumeProbeInFlight) {
            unawaited(_verifyWritePath());
          }
        });
    }
  }

  Future<void> _verifyWritePath() async {
    final bridge = _rpcBridge;
    if (bridge == null || !mounted || _resumeProbeInFlight) return;
    final seq = ++_resumeProbeSeq;
    _resumeProbeInFlight = true;
    debugPrint('[zr-resume] write-path probe arm seq=$seq');
    try {
      await bridge.call(
        'off-peak-task',
        'getCodingPlanSupport',
        timeout: const Duration(seconds: 25),
      );
      debugPrint('[zr-resume] write-path probe ok');
    } on RpcRemoteException catch (e) {
      debugPrint('[zr-resume] write-path probe rsp: ${e.message}');
      if (e.message.contains('no-services')) {
        unawaited(_reloadOnWriteDead(seq));
      }
    } catch (e) {
      debugPrint('[zr-resume] write-path probe dead: $e');
      unawaited(_reloadOnWriteDead(seq));
    } finally {
      _resumeProbeInFlight = false;
    }
  }

  Future<void> _reloadOnWriteDead(int seq) async {
    if (!mounted || seq != _resumeProbeSeq) return;
    await _reloadIfPageDead('resume-write-dead');
  }

  /// 回前台判定「不健康」时的统一处置。
  ///
  /// 判活依赖注入钩子发现宿主服务，钩子未就绪时会把「活着的页面」误判为断连；
  /// 页面仍能执行 JS 就不整页重载，交给网页客户端自己的重连，避免回前台白屏/
  /// 重连动画。只有页面真的无响应才重载。写通道探测失败与宽限期到期共用本条。
  Future<void> _reloadIfPageDead(String via) async {
    if (!mounted || _loading) return;
    final pageAlive = await _pageStillAlive();
    if (!ResumeHealthPolicy.shouldReloadForDeadPage(pageAlive: pageAlive)) {
      debugPrint('[zr-resume] $via but page alive -> skip reload');
      return;
    }
    _manualReload(via);
    ref.read(resumeReloadEpochProvider.notifier).bump();
  }

  /// 页面是否仍可执行 JS（2s 超时）；只有返回 false 才认为需要整页重载。
  Future<bool> _pageStillAlive() async {
    final controller = _controller;
    if (controller == null) return false;
    try {
      final state = await controller
          .evaluateJavascript(source: 'document.readyState')
          .timeout(const Duration(seconds: 2));
      return state is String && state.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  void _goHome() => ref
      .read(activeTabProvider.notifier)
      .set(ref.read(deviceListProvider).length);

  void _onBridgeMessage(String body) {
    if (!mounted) return;
    _lastWsActivity = DateTime.now();
    dynamic root;
    try {
      root = jsonDecode(body);
    } catch (_) {
      root = null;
    }
    final frameLed = RelayLedPolicy.onFrameRoot(root);
    if (frameLed != null) {
      _report(frameLed);
      if (frameLed == SessionStatus.live) {
        _onBecameLive();
      } else if (frameLed == SessionStatus.error) {
        _dismissVeil(clearSnapshot: true);
      }
    }

    final activeSession = ActiveSessionExtractor.parseRoot(root);
    if (activeSession != null) {
      _activeSessionId = activeSession;
      _activeSessionNotifier?.report(widget.device.id, activeSession);
    }
    final states = SessionStateExtractor.parseRoot(root);
    final removed = [
      ...SessionStateExtractor.parseRemovedRoot(root),
      ...TaskIndexExtractor.parseRemovedRoot(root),
      ...TaskIndexExtractor.parseArchivedRoot(root),
    ];
    _sessionIndexNotifier?.upsertAll(widget.device.id, states);
    _sessionIndexNotifier?.removeSessions(widget.device.id, removed);
    final snapshotTasks = TaskIndexExtractor.parseSnapshotRoot(root);
    if (snapshotTasks != null) {
      _sessionIndexNotifier?.replaceTasks(widget.device.id, snapshotTasks);
    } else {
      final taskEntries = TaskIndexExtractor.parseRoot(root);
      _sessionIndexNotifier?.upsertTasks(widget.device.id, taskEntries);
    }
    final resultTasks = TaskIndexExtractor.parseResultTasksRoot(root);
    if (resultTasks != null && resultTasks.isNotEmpty) {
      if (TaskIndexExtractor.isBootstrapResult(root)) {
        _sessionIndexNotifier?.replaceTasks(
          widget.device.id,
          resultTasks,
          preservePinned: true,
        );
      } else {
        _sessionIndexNotifier?.upsertTasks(widget.device.id, resultTasks);
      }
    }

    final codingPlan = CodingPlanSignalExtractor.parseRoot(root);
    if (codingPlan != null) {
      _automationNotifier?.reportSubscribed(widget.device.id, true);
    }
    final automationInputs = root != null
        ? <dynamic>[root]
        : body.startsWith('{')
        ? RpcCodec.parseConcatenatedJsonText(body)
        : const <dynamic>[];
    final offPeakFeed = AutomationFeed.offPeakOf(automationInputs);
    if (offPeakFeed.snapshot) {
      _automationNotifier?.replaceOffPeak(widget.device.id, offPeakFeed.tasks);
    } else if (offPeakFeed.tasks.length == 1) {
      _automationNotifier?.upsertOffPeak(
        widget.device.id,
        offPeakFeed.tasks.single,
      );
    }
    final autosFeed = AutomationFeed.automationsOf(automationInputs);
    if (autosFeed.snapshot) {
      _automationNotifier?.replaceAutomations(
        widget.device.id,
        autosFeed.automations,
      );
    } else if (autosFeed.automations.length == 1) {
      _automationNotifier?.upsertAutomation(
        widget.device.id,
        autosFeed.automations.single,
      );
    }
    final projects = RecentProjectsExtractor.parseRoot(root);
    if (projects != null) {
      _automationNotifier?.reportProjects(widget.device.id, projects);
    }

    final events = <ObservedEvent>[
      ...EventParser.parseRoot(root),
      ..._stateDiffer.apply(states, removed: removed),
    ];
    // P1-4：审批待办被动喂流（requestId/选项集供通知动作按钮回执）。
    final approvalSignals = ApprovalExtractor.parseRoot(root);
    if (approvalSignals.isNotEmpty) {
      _approvalCenterNotifier?.ingest(widget.device.id, approvalSignals);
    }
    _dispatchEvents(events);
  }

  /// 事件统一派发：gate（类型开关/前台可见性/免打扰）→ 事件流 → 本地通知。
  /// 前台 JS 链路（_onBridgeMessage）与后台心跳快照（_onBackgroundSnapshot）共用，
  /// 保证后台补发的完成事件走完全相同的 gate 语义。
  void _dispatchEvents(List<ObservedEvent> events) {
    if (events.isEmpty || !mounted) return;
    final devices = ref.read(deviceListProvider);
    final active = ref.read(activeTabProvider);
    final visibleId = active < devices.length ? devices[active].id : null;
    final appForeground =
        ref.read(appLifecycleProvider) == AppLifecycleState.resumed;
    final prefs = ref.read(notificationPrefsProvider);
    for (final event in events) {
      if (event.type == 'resolved') {
        final taskId = event.taskId;
        if (taskId != null) {
          NotifierService.instance.cancelPending(widget.device, taskId);
          _approvalCenterNotifier?.ingest(widget.device.id, [
            ApprovalSignal.resolved(taskId),
          ]);
        }
        _feedNotifier?.ingest(widget.device.id, event);
        continue;
      }
      if (!prefs.enabled(event.type)) continue;
      final notify = NotificationGate.shouldNotify(
        appForeground: appForeground,
        visibleDeviceId: visibleId,
        eventDeviceId: widget.device.id,
        activeSessionId: _activeSessionId,
        eventSessionId: event.taskId,
      );
      if (!notify) continue;
      // D3：完成类事件（后台心跳/前台链路/回前台补发可能重复）按
      // 设备+任务+类型去重，窗口期内只通知一次，防重复推送。
      if (event.type == 'completed' || event.type == 'error') {
        if (!NotifiedEventStore.instance.shouldNotify(
          widget.device.id,
          event.type,
          event.taskId,
        )) {
          debugPrint(
            '[zr-keepalive] dedup skip ${event.type} task=${event.taskId}',
          );
          continue;
        }
      }
      _feedNotifier?.ingest(widget.device.id, event);
      NotifierService.instance.notifyFrom(
        widget.device,
        event,
        l10n: AppLocalizations.of(context),
      );
    }
  }

  /// 后台心跳快照回传：注入 JS 在后台主动拉取宿主任务列表后经此 handler 回传。
  /// 用独立 StateDiffer 比对 phase 变化 → 复用 [_dispatchEvents] 弹完成通知，
  /// 使任务完成事件无需等回前台即可投递（D1 核心）。
  final StateDiffer _backgroundStateDiffer = StateDiffer();

  void _onBackgroundSnapshot(String body) {
    if (!mounted) return;
    final tasks = TaskIndexExtractor.parseResultTasks(body);
    if (tasks == null || tasks.isEmpty) {
      debugPrint('[zr-keepalive] bg snapshot empty/unparsed');
      return;
    }
    final events = _backgroundStateDiffer.apply(tasks);
    debugPrint(
      '[zr-keepalive] bg snapshot tasks=${tasks.length} events=${events.length}',
    );
    _dispatchEvents(events);
  }

  Future<void> _runServiceProbe() async {
    final bridge = _rpcBridge;
    if (bridge == null) return;
    final epoch = _readinessEpoch;
    try {
      final report = await ServiceProbe.run(bridge);
      if (!mounted || epoch != _readinessEpoch) return;
      final dump = report['dump'];
      if (dump is Map && dump['ok'] == true) {
        _reportServiceReadiness(ServiceReadiness.ready);
      } else if (dump is Map &&
          '${dump['error'] ?? ''}'.contains('no-services')) {
        _reportServiceReadiness(ServiceReadiness.unavailable);
      }
    } catch (_) {}
  }

  void _onViewStateSync(String body) {
    if (!mounted) return;
    final r = MobileViewStateSync.parse(body);
    if (!r.valid) return;
    _activeSessionId = r.taskId;
    _activeSessionNotifier?.report(widget.device.id, r.taskId);
  }

  URLRequest _freshRequest() =>
      URLRequest(url: WebUri(LinkBuilder.buildUrl(widget.device).toString()));

  /// v4/V2 页面登录用 `window.open` 弹窗完成 OAuth（主页面轮询票据）。
  /// 接管新窗口：带 windowId 时弹窗 WebView 会消费 transport，使
  /// opener 拿到真实 window 句柄；真实 URL 弹窗（target=_blank）直接
  /// 加载该 URL。未接管返回 false，行为退化为丢弃窗口。
  bool _openAuthPopup(CreateWindowAction action) {
    if (!mounted) return false;
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => AuthPopupPage(
            device: widget.device,
            windowId: action.windowId,
            initialRequest: action.request.url != null &&
                    action.request.url.toString() != 'about:blank'
                ? action.request
                : null,
          ),
        ),
      ),
    );
    return true;
  }

  Future<String?> _evaluateOnPage(String script) async {
    final controller = _controller;
    if (controller == null) return null;
    try {
      return await controller.evaluateJavascript(source: script) as String?;
    } catch (e) {
      debugPrint('[zr-vault] evaluate failed: $e');
      return null;
    }
  }

  UnmodifiableListView<UserScript> _userScripts(bool dark) =>
      UnmodifiableListView([
        UserScript(
          source: EventObserver.hookScriptFor(
            _dispatchPort ?? 0,
            _dispatchServer?.token ?? '',
          ),
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
        UserScript(
          source: WebTheme.seedScript(dark),
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      ]);

  Future<void> _syncWebTheme(bool dark) async {
    _appliedWebDark = dark;
    final controller = _controller;
    if (controller == null) return;
    try {
      await controller.evaluateJavascript(source: WebTheme.applyScript(dark));
    } catch (_) {}
    try {
      await controller.removeAllUserScripts();
      await controller.addUserScripts(userScripts: _userScripts(dark));
    } catch (_) {}
  }

  Future<void> _manualReload([String via = 'manual']) async {
    debugPrint('[zr-resume] reload via=$via');
    _resumeProbeSeq++;
    setState(() {
      _loading = true;
      _errorShown = false;
    });
    _report(SessionStatus.loading);
    await _controller?.loadUrl(urlRequest: _freshRequest());
  }

  Future<void> _onLoadError() async {
    final now = DateTime.now();
    if (now.difference(_lastAutoReload).inSeconds >= 30) {
      _lastAutoReload = now;
      _report(SessionStatus.loading);
      await _controller?.loadUrl(urlRequest: _freshRequest());
      return;
    }
    if (mounted) {
      setState(() => _errorShown = true);
      _report(SessionStatus.error);
      _dismissVeil(clearSnapshot: true);
    }
  }

  Future<void> _showSwitcher() async {
    final devices = ref.read(deviceListProvider);
    final l10n = AppLocalizations.of(context)!;
    await showZrSheet<void>(
      context: context,
      builder: (sheetContext) {
        final zt = sheetContext.zt;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 设备多时列表必须有界可滚动：无界 Column 会把行推出屏幕且不可滚动
            // （同型问题见问题十八 / expand 车道报告）。
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: [
                  for (final d in devices) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 2,
                      ),
                      child: Container(
                        decoration: BoxDecoration(
                          color: d.id == widget.device.id
                              ? zt.accentSubtle
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          border: d.id == widget.device.id
                              ? Border.all(color: zt.accentBorder)
                              : null,
                        ),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          leading: _Led(
                            status: ref.read(sessionStatusProvider)[d.id],
                          ),
                          title: Text(
                            d.displayName(l10n),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: d.id == widget.device.id
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                              color: d.id == widget.device.id
                                  ? zt.accent
                                  : zt.textHi,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              UnreadBadge(
                                feed: ref.read(eventFeedProvider)[d.id],
                              ),
                              if (d.id == widget.device.id) ...[
                                const SizedBox(width: 8),
                                Icon(Icons.check, color: zt.accent, size: 20),
                              ],
                            ],
                          ),
                          onTap: () {
                            Navigator.pop(sheetContext);
                            ZrHaptics.tap();
                            final index = ref
                                .read(deviceListProvider)
                                .indexOf(d);
                            ref.read(activeTabProvider.notifier).set(index);
                          },
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 6),
            Divider(indent: 16, endIndent: 16, color: zt.hairline),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: Icon(Icons.tune, color: zt.textLo),
              title: Text(
                l10n.manageTitle,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: zt.textLo,
                ),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                _goHome();
              },
            ),
          ],
        );
      },
    );
  }

  Future<void> _showSessionPanel() async {
    await showZrSheet<void>(
      context: context,
      isScrollControlled: true,
      maxHeightFactor: 0.72,
      builder: (sheetContext) {
        return Consumer(
          builder: (context, ref, _) {
            final sessionsMap = ref.watch(
              sessionIndexProvider,
            )[widget.device.id];
            final sorted = (sessionsMap?.values.toList() ?? <SessionState>[])
              ..sort(SessionRanking.compareSessions);
            final activeId = ref.watch(activeSessionProvider)[widget.device.id];
            return SessionPanelSheet(
              sessions: sorted,
              activeSessionId: activeId,
              deviceName: widget.device.displayName(
                AppLocalizations.of(context)!,
              ),
              onClose: () => Navigator.pop(sheetContext),
              onSessionTap: (sessionId) {
                Navigator.pop(sheetContext);
                _jumpToSession(sessionId);
              },
              onStopSession: (sessionId) => _stopGeneration(sessionId),
            );
          },
        );
      },
    );
  }

  Future<void> _jumpToSession(String sessionId) async {
    final controller = _controller;
    if (controller == null) return;
    final workspace = ref
        .read(sessionIndexProvider)[widget.device.id]?[sessionId]
        ?.workspace;
    try {
      await controller.evaluateJavascript(
        source: SessionJump.jumpScript(sessionId, workspace: workspace),
      );
    } catch (_) {}
  }

  /// P1-4：会话卡行内「停止」——stopGeneration（zcode-task 频道）。
  /// 失败提示用户在页面内操作（会话页兜底同款语义）。
  Future<void> _stopGeneration(String sessionId) async {
    final bridge = _rpcBridge;
    final l10n = AppLocalizations.of(context)!;
    if (bridge == null) {
      _showSessionNotReady();
      return;
    }
    final workspace = ref
        .read(sessionIndexProvider)[widget.device.id]?[sessionId]
        ?.workspacePath;
    final ok = await TaskActionsClient(
      bridge,
    ).stopGeneration(taskId: sessionId, workspacePath: workspace);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.approvalStopFailed)));
    }
  }

  Future<bool> _ensureServiceReady() async {
    final readiness =
        ref.read(serviceReadinessProvider)[widget.device.id] ??
        ServiceReadiness.unknown;
    if (!serviceNeedsProbe(readiness)) return true;
    final ready = await _probeServiceReady();
    if (ready != false) return true;
    _showSessionNotReady();
    return false;
  }

  Future<bool?> _probeServiceReady() async {
    final bridge = _rpcBridge;
    if (bridge == null) return null;
    final epoch = _readinessEpoch;
    final ready = await ServiceProbe.checkReady(bridge);
    if (!mounted || epoch != _readinessEpoch) return null;
    if (ready == true) {
      _reportServiceReadiness(ServiceReadiness.ready);
    } else if (ready == false) {
      _reportServiceReadiness(ServiceReadiness.unavailable);
    }
    return ready;
  }

  void _showSessionNotReady() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context)!.sessionNotReadyHint),
      ),
    );
  }

  Future<void> _openAutomation() async {
    final bridge = _rpcBridge;
    if (bridge == null) {
      _showSessionNotReady();
      return;
    }
    if (!await _ensureServiceReady()) return;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AutomationPage(device: widget.device, bridge: bridge),
      ),
    );
  }

  Future<void> _openUsage() async {
    final bridge = _rpcBridge;
    if (bridge == null) {
      _showSessionNotReady();
      return;
    }
    if (!await _ensureServiceReady()) return;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UsagePage(device: widget.device, bridge: bridge),
      ),
    );
  }

  Future<void> _openModelSettings() async {
    final bridge = _rpcBridge;
    if (bridge == null) {
      _showSessionNotReady();
      return;
    }
    if (!await _ensureServiceReady()) return;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            ModelSettingsPage(device: widget.device, bridge: bridge),
      ),
    );
  }

  Future<void> _openDiagnostics() async {
    final bridge = _rpcBridge;
    if (bridge == null) {
      _showSessionNotReady();
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DiagnosticsPage(
          device: widget.device,
          bridge: bridge,
        ),
      ),
    );
  }

  /// P1-6：桌面设置遥控。
  Future<void> _openDesktopSettings() async {
    final bridge = _rpcBridge;
    if (bridge == null) {
      _showSessionNotReady();
      return;
    }
    if (!await _ensureServiceReady()) return;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            DesktopSettingsPage(device: widget.device, bridge: bridge),
      ),
    );
  }

  /// P1-8：资产只读浏览。
  Future<void> _openAssets() async {
    final bridge = _rpcBridge;
    if (bridge == null) {
      _showSessionNotReady();
      return;
    }
    if (!await _ensureServiceReady()) return;
    if (!mounted) return;
    // 实测：sessionIndex 的 workspacePath 全 null，宿主 localStorage 才有真实值。
    final hostWorkspace = await _ensureHostWorkspacePath();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AssetsPage(
          device: widget.device,
          bridge: bridge,
          hostWorkspacePath: hostWorkspace ?? _activeWorkspacePath(),
        ),
      ),
    );
  }

  /// 宿主当前工作区回退源。
  ///
  /// 实测（2026-11-15 P0-2）：`sessionIndexProvider` 里会话的 `workspacePath`
  /// 全为 null，真实值在宿主 localStorage `zcode-workspace-expansion`，
  /// 形状为 `Record<workspacePath, boolean>`（取首个 key），旧版本可能直接存路径串。
  Future<String?> _readHostWorkspacePath() async {
    final raw = await _evaluateOnPage(
      "localStorage.getItem('zcode-workspace-expansion')",
    );
    if (raw == null || raw.isEmpty || raw == 'null') return null;
    var value = raw.trim();
    if (value.startsWith('"') && value.endsWith('"')) {
      value = value.substring(1, value.length - 1);
    }
    String? path;
    if (value.startsWith('{')) {
      try {
        final map = jsonDecode(value);
        if (map is Map && map.isNotEmpty) {
          final first = map.keys.first;
          if (first is String && first.isNotEmpty) path = first;
        }
      } catch (_) {}
    } else if (value.isNotEmpty) {
      path = value;
    }
    if (path != null && _hostWorkspacePath != path) {
      _hostWorkspacePath = path;
      if (mounted) setState(() {});
    }
    return path;
  }

  /// 宿主工作区（带缓存）：资产页 / Git 卡的回退源。
  Future<String?> _ensureHostWorkspacePath() async =>
      _hostWorkspacePath ?? await _readHostWorkspacePath();

  /// 当前（活动会话优先）工作区路径：Git 卡 / 资产页共用。
  String? _activeWorkspacePath() {
    final sessions = ref.read(sessionIndexProvider)[widget.device.id];
    if (sessions == null || sessions.isEmpty) return null;
    final activeId = ref.read(activeSessionProvider)[widget.device.id];
    return sessions[activeId]?.workspacePath ??
        sessions.values.map((s) => s.workspacePath).nonNulls.firstOrNull;
  }

  @override
  void dispose() {
    // P1-4：审批中心解绑。
    _approvalCenterNotifier?.detach(widget.device.id);
    _statusNotifier?.forget(widget.device.id);
    _feedNotifier?.forget(widget.device.id);
    _sessionIndexNotifier?.forget(widget.device.id);
    _activeSessionNotifier?.forget(widget.device.id);
    _automationNotifier?.forget(widget.device.id);
    _readinessNotifier?.forget(widget.device.id);
    _rpcBridge?.dispose();
    _dispatchServer?.dispose();
    _resumeGrace?.cancel();
    _backgroundHeartbeatTimer?.cancel();
    _cancelVeilTimers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(sessionStatusProvider)[widget.device.id];
    final l10n = AppLocalizations.of(context)!;
    ref.listen(appLifecycleProvider, (prev, next) {
      if (next == prev) return;
      debugPrint('[zr-resume] lifecycle $prev -> $next');
      _resumeWatch.onState(next, DateTime.now());
      // D1：回前台重置心跳节拍，避免下次切后台立刻连击。
      _syncBackgroundHeartbeat();
      if (next == AppLifecycleState.inactive ||
          next == AppLifecycleState.paused ||
          next == AppLifecycleState.hidden) {
        _pingDataWs();
        if (next == AppLifecycleState.inactive) {
          unawaited(_captureVeilSnapshot());
        }
      }
      if (next == AppLifecycleState.resumed &&
          prev != AppLifecycleState.resumed) {
        _pingDataWs();
        _onAppResume();
      }
    });
    // P4-7：通知直达 → 定位具体会话（webview 内滚动展开）。
    ref.listen(sessionJumpRequestProvider, (prev, next) {
      if (next == null || next.deviceId != widget.device.id) return;
      _jumpToSession(next.sessionId);
    });
    // P3-7：设置页「连接诊断」入口 → 打开本设备诊断页。
    // 命中即 consume：请求残留会让设置页的「无消费者」提示误报。
    ref.listen(diagnosticsOpenRequestProvider, (prev, next) {
      if (next == null || next.deviceId != widget.device.id) return;
      ref.read(diagnosticsOpenRequestProvider.notifier).consume();
      _openDiagnostics();
    });
    // Android 多代理切换后，进程级代理已变化；命中设备重载一次走新链路。
    ref.listen(proxyReloadRequestProvider, (prev, next) {
      if (!next.containsKey(widget.device.id)) return;
      ref.read(proxyReloadRequestProvider.notifier).consume(widget.device.id);
      _manualReload('device-proxy');
    });
    final webDark = Theme.of(context).brightness == Brightness.dark;
    if (_appliedWebDark != webDark) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncWebTheme(webDark);
      });
    }

    final devices = ref.watch(deviceListProvider);
    final activeTab = ref.watch(activeTabProvider);
    final isActive =
        activeTab < devices.length && devices[activeTab].id == widget.device.id;

    return PopScope(
      canPop: !isActive,
      onPopInvokedWithResult: (didPop, _) {
        if (!isActive || didPop) return;
        final scaffoldState = _scaffoldKey.currentState;
        if (scaffoldState != null && scaffoldState.isEndDrawerOpen) {
          scaffoldState.closeEndDrawer();
          return;
        }
        if (scaffoldState != null && scaffoldState.isDrawerOpen) {
          scaffoldState.closeDrawer();
          return;
        }
        ref
            .read(activeTabProvider.notifier)
            .set(ref.read(deviceListProvider).length);
      },
      child: Scaffold(
        key: _scaffoldKey,
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.tune),
            tooltip: l10n.manageTitle,
            onPressed: _goHome,
          ),
          title: Tooltip(
            message: l10n.sessionTitleTooltip(widget.device.displayName(l10n)),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: _showSwitcher,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _Led(status: status),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        widget.device.displayName(l10n),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: context.zt.textHi,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(Icons.expand_more, size: 20, color: context.zt.textLo),
                  ],
                ),
              ),
            ),
          ),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: _loading
                ? const LinearProgressIndicator(
                    minHeight: 2,
                    backgroundColor: Colors.transparent,
                  )
                : const SizedBox(height: 2, width: double.infinity),
          ),
          actions: [
            _ToolboxEntryButton(
              device: widget.device,
              onAutomationPressed: _openAutomation,
              onUsagePressed: _openUsage,
              onModelSettingsPressed: _openModelSettings,
              onDiagnosticsPressed: _openDiagnostics,
              onDesktopSettingsPressed: _openDesktopSettings,
              onAssetsPressed: _openAssets,
              gitClient: _rpcBridge == null
                  ? null
                  : GitOverviewClient(_rpcBridge!),
              workspacePath: _activeWorkspacePath() ?? _hostWorkspacePath,
              onOpened: () {
                unawaited(_ensureHostWorkspacePath());
              },
            ),
            IconButton(
              icon: const Icon(Icons.article_outlined),
              tooltip: l10n.sessionsPanelTooltip,
              onPressed: _showSessionPanel,
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: l10n.refreshTooltip,
              onPressed: _manualReload,
            ),
          ],
        ),
        body: Column(
          children: [
            AnimatedSize(
              duration: ZrMotion.duration(240),
              curve: ZrMotion.curve,
              child: _errorShown
                  ? Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: context.zt.danger.withValues(alpha: 0.10),
                        border: Border(
                          left: BorderSide(color: context.zt.danger, width: 3),
                        ),
                      ),
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 20,
                            color: context.zt.danger,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  l10n.statusError,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: context.zt.danger,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  l10n.errorBannerDetail,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: context.zt.textLo,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          _ErrorRetryButton(onPressed: _manualReload),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            AnimatedSize(
              duration: ZrMotion.duration(240),
              curve: ZrMotion.curve,
              child:
                  shouldShowIsolationFallback(
                    multiProfileSupported:
                        ref.watch(multiProfileSupportedProvider).value ?? true,
                  )
                  ? Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: context.zt.warn.withValues(alpha: 0.10),
                        border: Border(
                          left: BorderSide(color: context.zt.warn, width: 3),
                        ),
                      ),
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 20,
                            color: context.zt.warn,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              l10n.webviewIsolationUnsupportedHint,
                              style: TextStyle(
                                fontSize: 12,
                                color: context.zt.textLo,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: ColoredBox(
                color: context.zt.bg,
                child: _dispatchPort == null
                    ? const SizedBox.expand()
                    : Stack(
                        fit: StackFit.expand,
                        children: [
                          InAppWebView(
                            initialUrlRequest: _freshRequest(),
                            initialUserScripts: _userScripts(webDark),
                            initialSettings: InAppWebViewSettings(
                              javaScriptEnabled: true,
                              domStorageEnabled: true,
                              supportZoom: false,
                              transparentBackground: true,
                              underPageBackgroundColor: context.zt.bg,
                              useHybridComposition: false,
                              supportMultipleWindows: true,
                              javaScriptCanOpenWindowsAutomatically: true,
                              androidWebProfile: webProfileNameFor(
                                widget.device,
                              ),
                              // P3-7：桌面 UA 覆写实验开关（构造时应用，重开会话生效）。
                              userAgent: desktopUaFor(
                                ref.watch(uaDesktopProvider),
                              ),
                            ),
                            onCreateWindow: (controller, action) async =>
                                _openAuthPopup(action),
                            onRenderProcessGone: (_, detail) {
                              debugPrint(
                                '[zr-resume] rendererGone detail=$detail',
                              );
                              _onRendererTerminated('renderer-gone');
                            },
                            onWebContentProcessDidTerminate: (_) {
                              _onRendererTerminated('ios-web-process-terminated');
                            },
                            onWebViewCreated: (controller) {
                              _controller = controller;
                              if (kDebugMode) {
                                // Android 专有调试开关：iOS 平台实现会抛
                                // UnimplementedError，中断 onWebViewCreated 后续装配
                                //（表现为会话页空白、URL 不加载）。
                                if (PlatformCaps.isAndroid) {
                                  InAppWebViewController
                                      .setWebContentsDebuggingEnabled(true);
                                }
                                debugPrint(
                                  '[zr-diag] webview created dev=${widget.device.id}',
                                );
                              }
                              _rpcBridge = RpcBridge(
                                deviceId: widget.device.id,
                                dispatch: _dispatchServer!,
                                onServiceState: (ready) =>
                                    _reportServiceReadiness(
                                      ready
                                          ? ServiceReadiness.ready
                                          : ServiceReadiness.unavailable,
                                    ),
                              );
                              // P1-4：审批动作客户端注册（通知动作按钮回执）。
                              ref
                                  .read(approvalCenterProvider.notifier)
                                  .attach(widget.device.id, _rpcBridge!);
                              controller.addJavaScriptHandler(
                                handlerName: 'zrEvents',
                                callback: (args) {
                                  final body = args.isNotEmpty
                                      ? args.first
                                      : null;
                                  if (body is String) _onBridgeMessage(body);
                                  return null;
                                },
                              );
                              controller.addJavaScriptHandler(
                                handlerName: 'zrViewState',
                                callback: (args) {
                                  final body = args.isNotEmpty
                                      ? args.first
                                      : null;
                                  if (body is String) _onViewStateSync(body);
                                  return null;
                                },
                              );
                              controller.addJavaScriptHandler(
                                handlerName: 'zrWs',
                                callback: (args) {
                                  final body = args.isNotEmpty
                                      ? args.first
                                      : null;
                                  if (body is String) _onWsEvent(body);
                                  return null;
                                },
                              );
                              controller.addJavaScriptHandler(
                                handlerName: 'zrSvcResult',
                                callback: (args) {
                                  final body = args.isNotEmpty
                                      ? args.first
                                      : null;
                                  if (body is String) {
                                    _rpcBridge?.onSvcResult(body);
                                  }
                                  return null;
                                },
                              );
                              controller.addJavaScriptHandler(
                                handlerName: 'zrBgSnapshot',
                                callback: (args) {
                                  final body = args.isNotEmpty
                                      ? args.first
                                      : null;
                                  if (body is String) {
                                    _onBackgroundSnapshot(body);
                                  }
                                  return null;
                                },
                              );
                            },
                            onLoadStart: (_, _) {
                              if (mounted) {
                                _armVeil('page-load-start');
                                setState(() {
                                  _loading = true;
                                  _errorShown = false;
                                });
                                _report(SessionStatus.loading);
                                _automationNotifier?.reportSubscribed(
                                  widget.device.id,
                                  false,
                                );
                                _rpcBridge?.resetOffPeakProbe();
                                _rpcBridge?.resetServiceResolution();
                                _probeArmed = true;
                                _readinessEpoch++;
                                _readinessNotifier?.reset(widget.device.id);
                              }
                            },
                            onLoadStop: (_, _) {
                              if (mounted) {
                                setState(() => _loading = false);
                                _syncWebTheme(
                                  Theme.of(context).brightness ==
                                      Brightness.dark,
                                );
                                unawaited(_probeServiceReady());
                                unawaited(_ensureHostWorkspacePath());
                                if (_veil.visible) {
                                  _scheduleVeilPhaseCheck();
                                }
                              }
                            },
                            onReceivedError: (controller, request, error) async {
                              if (!mounted) return;
                              if (!PageLoadPolicy.isMainDocFailure(
                                request.isForMainFrame,
                              )) {
                                return;
                              }
                              setState(() => _loading = false);
                              await _onLoadError();
                            },
                            onReceivedHttpError:
                                (controller, request, errorResponse) async {
                                  if (!mounted) return;
                                  if (!PageLoadPolicy.isHttpFailure(
                                    request.isForMainFrame,
                                    errorResponse.statusCode,
                                  )) {
                                    return;
                                  }
                                  setState(() => _loading = false);
                                  await _onLoadError();
                                },
                          ),
                          Positioned.fill(
                            child: IgnorePointer(
                              ignoring: !_veil.visible,
                              child: AnimatedOpacity(
                                opacity: _veil.visible ? 1.0 : 0.0,
                                duration: ZrMotion.duration(200),
                                curve: ZrMotion.curve,
                                child: _ReconnectVeilOverlay(
                                  snapshot: _veilSnapshot,
                                  hint: l10n.reconnectingOverlayHint,
                                  dismissTooltip:
                                      l10n.reconnectingOverlayDismiss,
                                  onDismiss: _dismissVeil,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReconnectVeilOverlay extends StatelessWidget {
  const _ReconnectVeilOverlay({
    required this.snapshot,
    required this.hint,
    required this.dismissTooltip,
    required this.onDismiss,
  });

  final Uint8List? snapshot;
  final String hint;
  final String dismissTooltip;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final zt = context.zt;
    final bytes = snapshot;
    return ColoredBox(
      color: zt.bg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (bytes != null && bytes.isNotEmpty)
            Image.memory(
              bytes,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              gaplessPlayback: true,
            ),
          Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Tooltip(
                message: dismissTooltip,
                child: Material(
                  color: zt.surfaceHi.withValues(alpha: 0.92),
                  elevation: 2,
                  shape: StadiumBorder(
                    side: BorderSide(color: zt.hairline, width: 0.8),
                  ),
                  child: InkWell(
                    key: const Key('reconnect-veil-pill'),
                    customBorder: const StadiumBorder(),
                    onTap: onDismiss,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: zt.accent,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            hint,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: zt.textHi,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Led extends StatelessWidget {
  const _Led({required this.status});

  final SessionStatus? status;

  @override
  Widget build(BuildContext context) {
    return StatusLed(status: status, size: 8, showGlow: true);
  }
}

class _ToolboxEntryButton extends ConsumerWidget {
  const _ToolboxEntryButton({
    required this.device,
    required this.onAutomationPressed,
    required this.onUsagePressed,
    required this.onModelSettingsPressed,
    this.onDiagnosticsPressed,
    this.onDesktopSettingsPressed,
    this.onAssetsPressed,
    this.gitClient,
    this.workspacePath,
    this.onOpened,
  });

  final RemoteDevice device;

  /// 打开工具箱前的钩子（复查领券能力 / 预热宿主工作区缓存）。
  final VoidCallback? onOpened;

  final VoidCallback onAutomationPressed;
  final VoidCallback onUsagePressed;
  final VoidCallback onModelSettingsPressed;
  final VoidCallback? onDiagnosticsPressed;
  final VoidCallback? onDesktopSettingsPressed;
  final VoidCallback? onAssetsPressed;

  /// P1-7：Git 概览数据源（null 时 Git 卡置灰）。
  final GitOverviewClient? gitClient;

  /// P1-7：Git 卡的 workspacePath。
  final String? workspacePath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final autoBoard = ref.watch(automationProvider)[device.id];
    // P1-9：审批待办并入工具箱入口徽标（event_feed 的 permPending）。
    final permPending =
        ref.watch(eventFeedProvider)[device.id]?.permPending ?? false;
    final hasActiveNotice =
        (autoBoard?.queuedCount ?? 0) > 0 || permPending;

    return IconButton(
      icon: Badge(
        isLabelVisible: hasActiveNotice,
        smallSize: 8,
        backgroundColor: context.zt.danger,
        child: const Icon(Icons.grid_view_rounded, size: 20),
      ),
      tooltip: AppLocalizations.of(context)!.toolboxTitle,
      onPressed: () {
        onOpened?.call();
        showToolboxSheet(
          context: context,
          device: device,
          onAutomationPressed: onAutomationPressed,
          onUsagePressed: onUsagePressed,
          onModelSettingsPressed: onModelSettingsPressed,
          onDiagnosticsPressed: onDiagnosticsPressed,
          onDesktopSettingsPressed: onDesktopSettingsPressed,
          onAssetsPressed: onAssetsPressed,
          gitClient: gitClient,
          workspacePath: workspacePath,
        );
      },
    );
  }
}

class _ErrorRetryButton extends StatelessWidget {
  const _ErrorRetryButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final zt = context.zt;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: zt.danger.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: zt.danger.withValues(alpha: 0.30)),
        ),
        child: Text(
          AppLocalizations.of(context)!.retry,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: zt.danger,
          ),
        ),
      ),
    );
  }
}
