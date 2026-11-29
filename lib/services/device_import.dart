import '../models/device.dart';

/// 同一房间去重：`baseUrl`（Worker 源站）+ `roomId` 相同即视为同一设备。
RemoteDevice? findDuplicateByRoom(
  List<RemoteDevice> existing,
  RemoteDevice candidate,
) {
  if (candidate.roomId.isEmpty) return null;
  for (final d in existing) {
    if (d.baseUrl == candidate.baseUrl && d.roomId == candidate.roomId) {
      return d;
    }
  }
  return null;
}

RemoteDevice? findDuplicateByRoomExcept(
  List<RemoteDevice> existing,
  RemoteDevice candidate,
  String selfId,
) => findDuplicateByRoom(
  [for (final d in existing) if (d.id != selfId) d],
  candidate,
);
