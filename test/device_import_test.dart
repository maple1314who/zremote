import 'package:flutter_test/flutter_test.dart';
import 'package:zremote/models/device.dart';
import 'package:zremote/services/device_import.dart';

RemoteDevice _device(String roomId, {String origin = 'https://code.lemon.vin'}) =>
    RemoteDevice(
      id: 'id-$roomId',
      baseUrl: origin,
      roomId: roomId,
      label: '',
      createdAt: DateTime(2026, 1, 1),
    );

void main() {
  group('findDuplicateByRoom', () {
    test('同 origin + 同 roomId 命中：返回既有条目（不是新候选）', () {
      final existing = [_device('RoomAbCd123456')];
      final hit = findDuplicateByRoom(existing, _device('RoomAbCd123456'));
      expect(hit, same(existing.first));
    });

    test('不同 roomId 不命中', () {
      final existing = [_device('RoomAbCd123456')];
      expect(findDuplicateByRoom(existing, _device('RoomXyZ789012')), isNull);
    });

    test('候选 roomId 为空（旧设备/异常链接）不查重直接放行', () {
      final existing = [_device('')];
      expect(findDuplicateByRoom(existing, _device('')), isNull);
    });

    test('空列表不命中', () {
      expect(findDuplicateByRoom([], _device('RoomAbCd123456')), isNull);
    });

    test('同房间不同 Worker 源站视为不同设备', () {
      final existing = [_device('RoomAbCd123456')];
      expect(
        findDuplicateByRoom(
          existing,
          _device('RoomAbCd123456', origin: 'https://worker.example.com'),
        ),
        isNull,
      );
    });
  });

  group('findDuplicateByRoomExcept（更换链接流程）', () {
    test('撞自己的房间 → 放行（capability 轮换属合法更换）', () {
      final existing = [_device('RoomAbCd123456'), _device('RoomXyZ789012')];
      final hit = findDuplicateByRoomExcept(
        existing,
        _device('RoomAbCd123456'),
        'id-RoomAbCd123456',
      );
      expect(hit, isNull);
    });

    test('撞别的设备的房间 → 命中该设备（重复接入拦截）', () {
      final existing = [_device('RoomAbCd123456'), _device('RoomXyZ789012')];
      final hit = findDuplicateByRoomExcept(
        existing,
        _device('RoomXyZ789012'),
        'id-RoomAbCd123456',
      );
      expect(hit, same(existing.last));
    });
  });
}
