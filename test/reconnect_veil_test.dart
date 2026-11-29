import 'package:flutter_test/flutter_test.dart';
import 'package:zremote/services/reconnect_veil.dart';
import 'package:zremote/state/session_status.dart';

void main() {
  group('parseWebPagePhase', () {
    test('识别四种合法阶段并剥除引号/空白', () {
      expect(parseWebPagePhase('workspace'), WebPagePhase.workspace);
      expect(parseWebPagePhase('"workspace"'), WebPagePhase.workspace);
      expect(parseWebPagePhase('pairing'), WebPagePhase.pairing);
      expect(parseWebPagePhase('failed'), WebPagePhase.failed);
      expect(parseWebPagePhase('boot'), WebPagePhase.boot);
    });

    test('异常或未知值一律回退 boot（保守不误判就绪）', () {
      expect(parseWebPagePhase(null), WebPagePhase.boot);
      expect(parseWebPagePhase(''), WebPagePhase.boot);
      expect(parseWebPagePhase('unknown'), WebPagePhase.boot);
      expect(parseWebPagePhase(123), WebPagePhase.boot);
    });
  });

  group('ReconnectVeil', () {
    final t0 = DateTime(2026, 11, 29, 10, 0, 0);

    test('首次配对阶段永不激活遮罩（避免挡住等待桌面确认）', () {
      final veil = ReconnectVeil();
      expect(veil.hasBeenLive, isFalse);
      expect(veil.onRecoverableDisruption(t0), isFalse);
      expect(veil.visible, isFalse);
    });

    test('曾经进入工作区后，可恢复断连拉起遮罩，工作区恢复 live 后撤罩', () {
      final veil = ReconnectVeil();
      veil.markWorkspaceLive();
      expect(veil.onRecoverableDisruption(t0), isTrue);
      expect(veil.visible, isTrue);

      // 重复触发断连/onLoadStart 幂等，不重置 shownAt
      expect(
        veil.onRecoverableDisruption(t0.add(const Duration(seconds: 2))),
        isFalse,
      );
      expect(veil.shownAt, t0);

      // 重载还在 boot / pairing 阶段时继续遮住「授权完成正在接入」与加载壳
      expect(
        veil.onPhaseObserved(
          phase: WebPagePhase.boot,
          isLive: false,
          now: t0.add(const Duration(seconds: 1)),
        ),
        isFalse,
      );
      expect(veil.visible, isTrue);
      expect(
        veil.onPhaseObserved(
          phase: WebPagePhase.pairing,
          isLive: false,
          now: t0.add(const Duration(seconds: 2)),
        ),
        isFalse,
      );
      expect(veil.visible, isTrue);

      // 就算阶段已切到 workspace 但连接未 live，也不提前撤罩
      expect(
        veil.onPhaseObserved(
          phase: WebPagePhase.workspace,
          isLive: false,
          now: t0.add(const Duration(seconds: 3)),
        ),
        isFalse,
      );
      expect(veil.visible, isTrue);

      // live 且回到 workspace → 撤罩
      expect(
        veil.onPhaseObserved(
          phase: WebPagePhase.workspace,
          isLive: true,
          now: t0.add(const Duration(seconds: 3)),
        ),
        isTrue,
      );
      expect(veil.visible, isFalse);
    });

    test('终态失败（error 状态或页面 failed 态）立即撤罩露出报错', () {
      final veil = ReconnectVeil();
      veil.markWorkspaceLive();
      veil.onRecoverableDisruption(t0);
      expect(veil.visible, isTrue);

      expect(veil.onStatusChanged(SessionStatus.error), isTrue);
      expect(veil.visible, isFalse);

      // 再次拉起后由页面 failed 阶段撤罩
      veil.onRecoverableDisruption(t0.add(const Duration(seconds: 1)));
      expect(
        veil.onPhaseObserved(
          phase: WebPagePhase.failed,
          isLive: false,
          now: t0.add(const Duration(seconds: 2)),
        ),
        isTrue,
      );
      expect(veil.visible, isFalse);
    });

    test('超过 maxHold 安全阀自动撤罩（防永久卡旧截图）', () {
      final veil = ReconnectVeil(maxHold: const Duration(seconds: 10));
      veil.markWorkspaceLive();
      veil.onRecoverableDisruption(t0);

      expect(veil.isExpired(t0.add(const Duration(seconds: 9))), isFalse);
      expect(veil.isExpired(t0.add(const Duration(seconds: 10))), isTrue);
      expect(
        veil.onPhaseObserved(
          phase: WebPagePhase.pairing,
          isLive: false,
          now: t0.add(const Duration(seconds: 10)),
        ),
        isTrue,
      );
      expect(veil.visible, isFalse);
    });

    test('快照抓取门控：仅 live 且未遮罩且超过节流间隔才允许抓取', () {
      final veil = ReconnectVeil(
        snapshotMinInterval: const Duration(seconds: 4),
      );
      expect(veil.shouldCaptureSnapshot(isLive: false, now: t0), isFalse);
      expect(veil.shouldCaptureSnapshot(isLive: true, now: t0), isTrue);

      veil.recordSnapshotCaptured(t0);
      expect(
        veil.shouldCaptureSnapshot(
          isLive: true,
          now: t0.add(const Duration(seconds: 3)),
        ),
        isFalse,
      );
      expect(
        veil.shouldCaptureSnapshot(
          isLive: true,
          now: t0.add(const Duration(seconds: 4)),
        ),
        isTrue,
      );

      // 遮罩可见期间禁抓，避免把遮罩/重载画面写回缓存
      veil.markWorkspaceLive();
      veil.onRecoverableDisruption(t0.add(const Duration(seconds: 5)));
      expect(
        veil.shouldCaptureSnapshot(
          isLive: true,
          now: t0.add(const Duration(seconds: 10)),
        ),
        isFalse,
      );
    });

    test('更换连接配置时重置历史连通态，新房间首次配对不遮罩', () {
      final veil = ReconnectVeil();
      veil.markWorkspaceLive();
      veil.onRecoverableDisruption(t0);
      expect(veil.visible, isTrue);

      veil.resetForNewConnection();
      expect(veil.hasBeenLive, isFalse);
      expect(veil.visible, isFalse);
      expect(veil.onRecoverableDisruption(t0.add(const Duration(seconds: 1))), isFalse);
    });
  });
}
