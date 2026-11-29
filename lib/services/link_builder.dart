import 'dart:core';

import 'package:uuid/uuid.dart';

import '../models/device.dart';

/// LCode 远控链接解析。
///
/// 权威实现：`LemonCode-main/packages/web/src/remote/pairingDeepLink.ts`。
/// 形态：`https://<worker-host>/p/<roomId>#c=<capability>`
/// - roomId 取 `/p/` 之后路径段，`^[A-Za-z0-9_-]{8,64}$`；
/// - capability 只从 fragment 的 `c=` 读取，`^[A-Za-z0-9_-]{8,128}$`，可缺省
///   （已配对设备重开同一房间时页面改用本地设备凭据）；
/// - 只接受 http/https；其余形态（含旧 ZCode `zcode.z.ai/remote?...`）一律拒绝。
class LinkBuilder {
  static const kDefaultWorkerOrigin = 'https://code.lemon.vin';

  static final RegExp _roomIdPattern = RegExp(r'^[A-Za-z0-9_-]{8,64}$');
  static final RegExp _tokenPattern = RegExp(r'^[A-Za-z0-9_-]{8,128}$');
  static const _pathPrefix = '/p/';

  static RemoteDevice? parse(String input, {String? id, DateTime? now}) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    if (uri.host.isEmpty) return null;

    if (!uri.path.startsWith(_pathPrefix)) return null;
    final roomId = uri.path.substring(_pathPrefix.length).replaceAll(
      RegExp(r'/+$'),
      '',
    );
    if (!_roomIdPattern.hasMatch(roomId)) return null;

    final capability = _capabilityOf(uri.fragment);
    if (capability == null) return null;

    final origin = uri.hasPort
        ? '${uri.scheme}://${uri.host}:${uri.port}'
        : '${uri.scheme}://${uri.host}';

    final label = uri.queryParameters['name'] ?? '';
    return RemoteDevice(
      id: id ?? const Uuid().v4(),
      baseUrl: origin,
      roomId: roomId,
      capability: capability,
      label: label,
      createdAt: now ?? DateTime.now(),
    );
  }

  /// fragment 里的 `c=`：缺省返回空串（合法），格式不符返回 null（非法）。
  static String? _capabilityOf(String fragment) {
    if (fragment.isEmpty) return '';
    String? raw;
    try {
      raw = Uri.splitQueryString(fragment)['c'];
    } catch (_) {
      return null;
    }
    if (raw == null || raw.isEmpty) return '';
    return _tokenPattern.hasMatch(raw) ? raw : null;
  }

  static Uri buildUrl(RemoteDevice device, {DateTime? now}) => device.url;
}
