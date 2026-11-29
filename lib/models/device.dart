/// LCode 远控设备（CF Worker 隧道）。
///
/// 权威链路见 `docs/架构设计/子系统-远程连接.md`：
/// 手机加载 `https://<worker>/p/<roomId>#c=<capability>`，配对与设备凭据由页面内
/// 官方 Web 客户端完成，本模型只保存重开该页面所需的信息。
class RemoteDevice {
  RemoteDevice({
    required this.id,
    required this.baseUrl,
    required this.roomId,
    this.capability = '',
    this.params = const {},
    required this.label,
    required this.createdAt,
    this.unsupported = false,
  });

  final String id;

  /// Worker 源站（如 `https://code.lemon.vin`），不含 `/p/<roomId>`。
  final String baseUrl;

  /// 房间 id（URL 路径段，`^[A-Za-z0-9_-]{8,64}$`）。
  final String roomId;

  /// 一次性配对 capability（fragment `c=`）；已配对重连时可空。
  final String capability;

  /// 本机偏好（`pinned` / `notifyOverride`），不承载链接参数。
  final Map<String, String> params;

  final String label;

  final DateTime createdAt;

  /// 旧版 ZCode 设备记录：保留展示但不可连接，由用户手动删除。
  final bool unsupported;

  /// 会话页要加载的地址。
  Uri get url {
    final base = Uri.parse(baseUrl);
    final query = label.isEmpty ? null : 'name=${Uri.encodeComponent(label)}';
    final fragment = capability.isEmpty ? null : 'c=$capability';
    return Uri(
      scheme: base.scheme,
      userInfo: base.userInfo.isEmpty ? null : base.userInfo,
      host: base.host,
      port: base.port,
      path: '/p/$roomId',
      query: query,
      fragment: fragment,
    );
  }

  String get roomIdSuffix =>
      roomId.length <= 6 ? roomId : roomId.substring(roomId.length - 6);

  Map<String, dynamic> toJson() => {
    'id': id,
    'baseUrl': baseUrl,
    'roomId': roomId,
    'capability': capability,
    'params': params,
    'label': label,
    'createdAt': createdAt.toIso8601String(),
    'unsupported': unsupported,
  };

  /// 旧记录（ZCode 链接）没有 `roomId`：标记 [unsupported] 而非丢弃，
  /// 避免升级时静默清空用户设备库。
  static RemoteDevice fromJson(Map<String, dynamic> json) {
    final roomId = json['roomId'] as String? ?? '';
    final rawParams = json['params'];
    return RemoteDevice(
      id: json['id'] as String,
      baseUrl: json['baseUrl'] as String? ?? '',
      roomId: roomId,
      capability: json['capability'] as String? ?? '',
      params: rawParams is Map
          ? {
              for (final entry in rawParams.entries)
                '${entry.key}': '${entry.value}',
            }
          : const {},
      label: json['label'] as String? ?? '',
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      unsupported: json['unsupported'] as bool? ?? roomId.isEmpty,
    );
  }

  RemoteDevice copyWith({
    String? label,
    String? capability,
    Map<String, String>? params,
    bool? unsupported,
  }) => RemoteDevice(
    id: id,
    baseUrl: baseUrl,
    roomId: roomId,
    capability: capability ?? this.capability,
    params: params ?? Map.of(this.params),
    label: label ?? this.label,
    createdAt: createdAt,
    unsupported: unsupported ?? this.unsupported,
  );
}
