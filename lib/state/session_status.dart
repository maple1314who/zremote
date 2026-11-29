import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

enum SessionStatus { loading, live, error }

class RelayLedPolicy {
  RelayLedPolicy._();

  static const terminalReasons = <String>[
    'desktop-disconnected',
    'desktop-bootstrap-timeout',
    'connection-recovery-timeout',
    'session-not-found',
    'session-expired',
    'session-conflict',
    'workspace-closed',
    'invalid-mobile-connection',
    'kicked',
  ];

  static const _recoverableErrorCodes = <String>{
    'DEVICE_OFFLINE',
    'INTERNAL',
  };

  static SessionStatus? onFrame(String body) {
    if (!body.startsWith('{')) return null;
    try {
      return onFrameRoot(jsonDecode(body));
    } catch (_) {
      return null;
    }
  }

  static SessionStatus? onFrameRoot(dynamic root) {
    if (root is! Map) return null;
    switch (root['type']) {
      case 'data':
      case 'bridge.open':
      case 'pong':
        return SessionStatus.live;
      case 'error':
        final code = '${root['code'] ?? ''}';
        return _recoverableErrorCodes.contains(code)
            ? null
            : SessionStatus.error;
      default:
        return null;
    }
  }

  /// LCode Worker 语义化关闭码（`packages/web/src/remote/pairingFrames.ts`）。
  /// 终态：鉴权失败/协议错误/房间不存在/过期/作废/停止或吊销。
  static const _lcodeTerminalCloseCodes = <int>{
    4002,
    4003,
    4004,
    4005,
    4006,
    4007,
  };

  /// 可恢复：心跳超时、忙（旧套接字未回收），页面会自行有界重试。
  static const _lcodeRetryCloseCodes = <int>{4001, 4008};

  static bool isRelayTransport(String? url) {
    if (url == null || url.isEmpty) return false;
    final path = Uri.tryParse(url)?.path ?? '';
    // LCode 数据套接字为 `/ws?roomId=…`；配对套接字 `/ws/pair` 不是业务通道。
    if (path == '/ws') return true;
    if (path.startsWith('/ws/remote-control/')) return false;
    return path.startsWith('/ws/remote/');
  }

  static SessionStatus? onWsEvent(Map<String, dynamic> event) {
    if (!isRelayTransport(event['u'] as String?)) return null;
    switch (event['s']) {
      case 'open':
        return SessionStatus.loading;
      case 'data':
        return SessionStatus.live;
      case 'closed':
        final code = event['c'];
        if (code is int) {
          if (_lcodeTerminalCloseCodes.contains(code)) {
            return SessionStatus.error;
          }
          if (_lcodeRetryCloseCodes.contains(code)) {
            return SessionStatus.loading;
          }
          // 1000 是页面自行处理的终态（配对成功/失败页），不改 LED 语义。
          if (code == 1000) return null;
        }
        final reason = '${event['r'] ?? ''}';
        for (final terminal in terminalReasons) {
          if (reason.contains(terminal)) return SessionStatus.error;
        }
        return SessionStatus.loading;
    }
    return null;
  }
}

abstract final class PageLoadPolicy {
  static bool isMainDocFailure(bool? isForMainFrame) =>
      isForMainFrame == true;

  static bool isHttpFailure(bool? isForMainFrame, int? statusCode) =>
      isForMainFrame == true && (statusCode ?? 0) >= 400;
}

class SessionStatusNotifier extends Notifier<Map<String, SessionStatus>> {
  @override
  Map<String, SessionStatus> build() => const {};

  void report(String deviceId, SessionStatus status) {
    if (state[deviceId] == status) return;
    state = {...state, deviceId: status};
  }

  void forget(String deviceId) {
    if (!state.containsKey(deviceId)) return;
    state = Map.of(state)..remove(deviceId);
  }
}

final sessionStatusProvider =
    NotifierProvider<SessionStatusNotifier, Map<String, SessionStatus>>(
      SessionStatusNotifier.new,
    );
