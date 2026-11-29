import 'package:flutter_test/flutter_test.dart';
import 'package:zremote/services/deep_link.dart';

void main() {
  group('extractRemoteLink 白名单（LCode 配对链接）', () {
    const pairing =
        'https://code.lemon.vin/p/RoomAbCd123456#c=CapAbCd1234567890';
    const reconnect = 'https://code.lemon.vin/p/RoomAbCd123456';
    const selfHosted =
        'https://worker.example.com:8443/p/RoomAbCd123456#c=CapAbCd1234567890';

    test('官方托管域名 /p/ 直链放行', () {
      expect(extractRemoteLink(pairing), pairing);
      expect(extractRemoteLink(reconnect), reconnect);
      expect(extractRemoteLink('  $pairing  '), pairing); // 去空白
    });

    test('包装形态解包：zrsong://import 与 zremote://import 均可', () {
      for (final scheme in ['zrsong', 'zremote']) {
        final wrapped = Uri.parse('$scheme://import')
            .replace(queryParameters: {'url': pairing})
            .toString();
        expect(extractRemoteLink(wrapped), pairing);
      }
    });

    test('包装形态允许自建 Worker 域名（/p/ 路径）', () {
      final wrapped = Uri.parse('zrsong://import')
          .replace(queryParameters: {'url': selfHosted})
          .toString();
      expect(extractRemoteLink(wrapped), selfHosted);
    });

    test('host 白名单外拒绝（大小写规范化不改变判定）', () {
      expect(
        extractRemoteLink(
          'https://evil.example.com/p/RoomAbCd123456#c=CapAbCd1234567890',
        ),
        isNull,
      );
      expect(
        extractRemoteLink(
          'https://CODE.LEMON.VIN/p/RoomAbCd123456#c=CapAbCd1234567890',
        ),
        pairing.replaceFirst('code.lemon.vin', 'CODE.LEMON.VIN'),
      );
    });

    test('非 /p/ 路径一律拒绝', () {
      expect(extractRemoteLink('https://code.lemon.vin/'), isNull);
      expect(extractRemoteLink('https://code.lemon.vin/remote/v4?sid=x'),
          isNull);
      expect(extractRemoteLink('https://code.lemon.vin/pfoo/RoomAbCd123456'),
          isNull);
      expect(
        extractRemoteLink(
          'https://zcode.z.ai/remote/v4?sid=d_C86Q4CvTZue7qr2utCSsvY',
        ),
        isNull,
      );
    });

    test('scheme 与空值拒绝', () {
      expect(extractRemoteLink(''), isNull);
      expect(extractRemoteLink('   '), isNull);
      expect(extractRemoteLink('http://code.lemon.vin/p/RoomAbCd123456'),
          isNull);
      expect(extractRemoteLink('zremote://import'), isNull); // 无 url 参数
      expect(extractRemoteLink('zrsong://import'), isNull); // 无 url 参数
      expect(
        extractRemoteLink(
          Uri.parse('zremote://other').replace(queryParameters: {
            'url': pairing,
          }).toString(),
        ),
        isNull,
      );
      // 包装内目标非 /p/ 路径拒。
      expect(
        extractRemoteLink(
          Uri.parse('zremote://import').replace(queryParameters: {
            'url': 'https://code.lemon.vin/remote/v4?sid=x',
          }).toString(),
        ),
        isNull,
      );
      expect(extractRemoteLink('not a url'), isNull);
    });
  });
}
