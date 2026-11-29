import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 深链导入（P4-1，开发计划 20261115-0901）。
///
/// 原生侧（MainActivity）把 VIEW intent 的 dataString 经
/// MethodChannel('zremote/deeplink') 送上来：冷启动走 `initial` 拉取，
/// 热启动（singleTop onNewIntent）走 `onLink` 推送。
///
/// LCode 白名单（对齐官方托管域名与配对深链形态
/// `https://<host>/p/<roomId>#c=<capability>`）：
/// - `https://code.lemon.vin/p/...`（官方托管）；
/// - 包装形态 `zrsong://import?url=<urlencoded 上述链接>`（新 scheme），
///   兼容旧 `zremote://import`；包装内允许任意 https 自建 Worker 域名
///   （域名无法在 manifest 静态通配，只能经包装/扫码/粘贴进入）。
/// - 其余一律拒绝。
class DeepLinkService {
  static const MethodChannel _channel = MethodChannel('zremote/deeplink');
  static final List<void Function(String)> _listeners = [];

  /// 冷启动 intent 里的链接；无 / 平台未实现 / 非深链启动时返回 null。
  static Future<String?> initialLink() async {
    try {
      return await _channel.invokeMethod<String>('initial');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 热启动链接回调；测试环境可重复注册（后注册者也会收到）。
  static void listen(void Function(String) onLink) {
    _listeners.add(onLink);
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onLink' && call.arguments is String) {
        for (final cb in List.of(_listeners)) {
          cb(call.arguments as String);
        }
      }
      return null;
    });
  }

  /// 仅测试用：清空 listen 注册的回调。
  @visibleForTesting
  static void resetListenersForTest() => _listeners.clear();
}

/// 官方托管 Worker 域名（配对链接默认来源）。
const String kOfficialWorkerHost = 'code.lemon.vin';

/// 白名单提取：合法时返回可直接交给 [LinkBuilder.parse] 的 https 链接；
/// 不合规返回 null。
String? extractRemoteLink(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.host.isEmpty) return null;

  bool isPairingPath(Uri u) => u.path.startsWith('/p/');

  if (uri.scheme == 'https') {
    if (uri.host != kOfficialWorkerHost) return null;
    if (!isPairingPath(uri)) return null;
    return trimmed;
  }
  if ((uri.scheme == 'zrsong' || uri.scheme == 'zremote') &&
      uri.host == 'import') {
    final target = uri.queryParameters['url'];
    if (target == null) return null;
    final inner = Uri.tryParse(target);
    if (inner == null) return null;
    if (inner.scheme != 'https' || inner.host.isEmpty) return null;
    if (!isPairingPath(inner)) return null;
    return target;
  }
  return null;
}
