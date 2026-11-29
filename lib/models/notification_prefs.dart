class NotificationPrefs {
  const NotificationPrefs({
    this.approval = true,
    this.complete = false,
    this.fail = false,
    this.dndStartMinutes = 0,
    this.dndEndMinutes = 0,
  });

  final bool approval;

  final bool complete;

  final bool fail;

  /// 免打扰起始（一天内分钟数，0-1439）。start==end 表示关闭（默认）。
  final int dndStartMinutes;

  /// 免打扰结束（一天内分钟数，0-1439）。跨零点窗口（如 23:00-08:00）
  /// 由 start>end 表达。
  final int dndEndMinutes;

  bool get dndEnabled => dndStartMinutes != dndEndMinutes;

  NotificationPrefs copyWith({
    bool? approval,
    bool? complete,
    bool? fail,
    int? dndStartMinutes,
    int? dndEndMinutes,
  }) => NotificationPrefs(
    approval: approval ?? this.approval,
    complete: complete ?? this.complete,
    fail: fail ?? this.fail,
    dndStartMinutes: dndStartMinutes ?? this.dndStartMinutes,
    dndEndMinutes: dndEndMinutes ?? this.dndEndMinutes,
  );

  bool enabled(String eventType) => switch (eventType) {
    'permission_request' || 'elicitation_request' => approval,
    'completed' => complete,
    'error' => fail,
    _ => false,
  };
}
