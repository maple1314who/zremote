import 'package:flutter_test/flutter_test.dart';
import 'package:zremote/models/device.dart';
import 'package:zremote/services/link_builder.dart';

void main() {
  const sampleUrl =
      'https://code.lemon.vin/p/RoomAbCd123456#c=CapAbCd1234567890';
  const reconnectUrl = 'https://code.lemon.vin/p/RoomAbCd123456';

  group('LinkBuilder.parse', () {
    test('官方配对链接：roomId / capability / origin 入库', () {
      final d = LinkBuilder.parse(sampleUrl)!;
      expect(d.roomId, 'RoomAbCd123456');
      expect(d.capability, 'CapAbCd1234567890');
      expect(d.baseUrl, 'https://code.lemon.vin');
      expect(d.label, '');
      expect(d.url.toString(), sampleUrl);
    });

    test('已配对重连链接（无 capability）合法', () {
      final d = LinkBuilder.parse(reconnectUrl)!;
      expect(d.roomId, 'RoomAbCd123456');
      expect(d.capability, '');
      expect(d.url.toString(), reconnectUrl);
    });

    test('自建 Worker 域名可用，name 作为 label', () {
      final d = LinkBuilder.parse(
        'https://worker.example.com:8443/p/RoomAbCd123456#c=CapAbCd1234567890?name=x',
      );
      // name 在 query 而非 fragment；这里只验证域名与端口解析。
      expect(d, isNull);
      final named = LinkBuilder.parse(
        'https://worker.example.com:8443/p/RoomAbCd123456?name=MyPC#c=CapAbCd1234567890',
      )!;
      expect(named.baseUrl, 'https://worker.example.com:8443');
      expect(named.label, 'MyPC');
    });

    test('旧 ZCode 链接一律拒收', () {
      expect(
        LinkBuilder.parse(
          'https://zcode.z.ai/remote/v4?sid=d_TestSid000000000000&hash=AbCdEf123%3D',
        ),
        isNull,
      );
    });

    test('roomId / capability 格式非法拒收', () {
      expect(LinkBuilder.parse('https://code.lemon.vin/p/short#c=CapAbCd1234567890'),
          isNull);
      expect(LinkBuilder.parse('https://code.lemon.vin/p/RoomAbCd123456#c=x'),
          isNull);
      expect(
          LinkBuilder.parse(
              'https://code.lemon.vin/p/RoomAbCd123456#c=cap with space'),
          isNull);
    });

    test('非 http(s) 与垃圾输入拒收', () {
      expect(LinkBuilder.parse('zrsong://import?url=https://code.lemon.vin/p/RoomAbCd123456'),
          isNull);
      expect(LinkBuilder.parse('javascript:alert(1)'), isNull);
      expect(LinkBuilder.parse(''), isNull);
      expect(LinkBuilder.parse('   '), isNull);
      expect(LinkBuilder.parse('随便什么文字'), isNull);
      expect(LinkBuilder.parse('http://'), isNull);
    });
  });

  group('LinkBuilder.buildUrl', () {
    test('原样返回设备会话地址', () {
      final d = LinkBuilder.parse(sampleUrl)!;
      expect(
        LinkBuilder.buildUrl(d, now: DateTime.fromMillisecondsSinceEpoch(1))
            .toString(),
        sampleUrl,
      );
    });
  });

  group('RemoteDevice', () {
    test('JSON 往返无损', () {
      final d = LinkBuilder.parse(sampleUrl)!;
      final restored = RemoteDevice.fromJson(d.toJson());
      expect(restored.id, d.id);
      expect(restored.baseUrl, d.baseUrl);
      expect(restored.roomId, d.roomId);
      expect(restored.capability, d.capability);
      expect(restored.params, d.params);
      expect(restored.label, d.label);
      expect(restored.createdAt, d.createdAt);
      expect(restored.unsupported, isFalse);
    });

    test('roomIdSuffix 取尾部 6 位', () {
      final d = LinkBuilder.parse(sampleUrl)!;
      expect(d.roomIdSuffix, '123456');
    });

    test('rename 只改 label', () {
      final d = LinkBuilder.parse(sampleUrl)!;
      final r = d.copyWith(label: '工作机');
      expect(r.label, '工作机');
      expect(r.id, d.id);
      expect(r.roomId, d.roomId);
      expect(r.capability, d.capability);
    });

    test('旧 ZCode 记录缺 roomId → 标记 unsupported 而非丢弃', () {
      final old = RemoteDevice.fromJson({
        'id': 'legacy-1',
        'baseUrl': 'https://zcode.z.ai/remote/v4',
        'label': '旧设备',
        'createdAt': '2026-01-01T00:00:00.000',
      });
      expect(old.unsupported, isTrue);
      expect(old.roomId, '');
      expect(old.capability, '');
      expect(old.toJson()['unsupported'], isTrue);
    });

    test('unsupported 记录保留原值，copyWith 可切换', () {
      final d = LinkBuilder.parse(sampleUrl)!;
      expect(d.copyWith(unsupported: true).unsupported, isTrue);
      expect(d.copyWith(label: 'x').unsupported, isFalse);
    });
  });
}
