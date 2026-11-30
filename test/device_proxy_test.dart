import 'package:flutter_test/flutter_test.dart';
import 'package:zremote/models/device.dart';
import 'package:zremote/services/device_proxy.dart';

RemoteDevice _device(
  String id, {
  String baseUrl = 'https://code.lemon.vin',
  String? proxy,
  bool unsupported = false,
}) {
  final params = <String, String>{};
  if (proxy != null) params[kDeviceProxyParamKey] = proxy;
  return RemoteDevice(
    id: id,
    baseUrl: baseUrl,
    roomId: 'Room${id}12345678',
    label: 'device-$id',
    createdAt: DateTime(2026),
    params: params,
    unsupported: unsupported,
  );
}

class _FakeBackend implements DeviceProxyBackend {
  _FakeBackend({this.supported = true, this.applyError});

  final bool supported;
  Object? applyError;
  final List<String> applied = [];
  int clearCalls = 0;

  @override
  Future<bool> isSupported() async => supported;

  @override
  String signatureFor(DeviceProxyPlan plan) => plan.signatureFor(ios: false);

  @override
  Future<void> apply(DeviceProxyPlan plan) async {
    final error = applyError;
    if (error != null) throw error;
    applied.add(plan.signatureFor(ios: false));
  }

  @override
  Future<void> clear() async {
    clearCalls++;
  }
}

void main() {
  group('ProxyEndpoint.tryParse', () {
    test('host:port 默认 http 并规范化', () {
      final endpoint = ProxyEndpoint.tryParse(' 127.0.0.1:7890 ')!;
      expect(endpoint.scheme, 'http');
      expect(endpoint.host, '127.0.0.1');
      expect(endpoint.port, 7890);
      expect(endpoint.url, 'http://127.0.0.1:7890');
    });

    test('支持 http/https/socks5 与 socks 别名', () {
      expect(
        ProxyEndpoint.tryParse('https://proxy.example:8443')?.url,
        'https://proxy.example:8443',
      );
      expect(
        ProxyEndpoint.tryParse('socks5://10.0.0.2:1080')?.url,
        'socks5://10.0.0.2:1080',
      );
      expect(
        ProxyEndpoint.tryParse('socks://10.0.0.2:1080')?.url,
        'socks5://10.0.0.2:1080',
      );
    });

    test('IPv6 地址输出带方括号', () {
      final endpoint = ProxyEndpoint.tryParse('http://[::1]:7890')!;
      expect(endpoint.host, '::1');
      expect(endpoint.url, 'http://[::1]:7890');
    });

    test('拒绝非法格式', () {
      for (final raw in <String>[
        '',
        '   ',
        'http://',
        'http://host',
        'http://host:0',
        'http://host:70000',
        'http://host:port',
        'http://host:80/path',
        'http://host:80?x=1',
        'http://host:80#frag',
        'http://user:pass@host:80',
        'ftp://host:21',
      ]) {
        expect(ProxyEndpoint.tryParse(raw), isNull, reason: '应拒绝 "$raw"');
      }
    });
  });

  group('DeviceProxyPlan', () {
    test('同代理服务器合并设备域名，不同服务器分组', () {
      final plan = DeviceProxyPlan.fromDevices([
        _device('a', proxy: '127.0.0.1:7890'),
        _device('b', proxy: 'http://127.0.0.1:7890'),
        _device(
          'c',
          baseUrl: 'https://other.example',
          proxy: 'socks5://10.0.0.2:1080',
        ),
      ], activeDeviceId: 'a');

      expect(plan.groups, hasLength(2));
      expect(plan.groups.first.endpoint.url, 'http://127.0.0.1:7890');
      expect(plan.groups.first.hosts, ['code.lemon.vin']);
      expect(plan.groups.last.endpoint.url, 'socks5://10.0.0.2:1080');
      expect(plan.groups.last.hosts, ['other.example']);
      expect(plan.androidGroup?.endpoint.url, 'http://127.0.0.1:7890');
    });

    test('忽略旧记录、非法地址与空域名', () {
      final plan = DeviceProxyPlan.fromDevices([
        _device('old', proxy: '127.0.0.1:7890', unsupported: true),
        _device('bad', proxy: 'http://host'),
        _device('empty', baseUrl: '', proxy: '127.0.0.1:7890'),
        _device('ok', proxy: '127.0.0.1:7890'),
      ]);

      expect(plan.groups, hasLength(1));
      expect(plan.groups.single.hosts, ['code.lemon.vin']);
    });

    test('Android 组优先当前设备，否则取域名最多的组', () {
      final devices = [
        _device('a', proxy: '127.0.0.1:7890'),
        _device('b', baseUrl: 'https://b.example', proxy: '127.0.0.1:9000'),
        _device('c', baseUrl: 'https://c.example', proxy: '127.0.0.1:9000'),
      ];

      expect(
        DeviceProxyPlan.fromDevices(
          devices,
          activeDeviceId: 'a',
        ).androidGroup?.endpoint.url,
        'http://127.0.0.1:7890',
      );
      expect(
        DeviceProxyPlan.fromDevices(
          devices,
          activeDeviceId: 'c',
        ).androidGroup?.endpoint.url,
        'http://127.0.0.1:9000',
      );
      expect(
        DeviceProxyPlan.fromDevices(devices).androidGroup?.endpoint.url,
        'http://127.0.0.1:9000',
      );
    });

    test('空计划的签名固定为 direct', () {
      final plan = DeviceProxyPlan.fromDevices(const []);
      expect(plan.isEmpty, isTrue);
      expect(plan.signatureFor(ios: true), 'direct');
      expect(plan.signatureFor(ios: false), 'direct');
    });
  });

  group('DeviceProxyService', () {
    test('相同计划只下发一次', () async {
      final backend = _FakeBackend();
      final service = DeviceProxyService(backend: backend);
      final devices = [_device('a', proxy: '127.0.0.1:7890')];

      final first = await service.sync(devices);
      expect(first.supported, isTrue);
      expect(first.applied, isTrue);
      expect(first.error, isNull);

      final second = await service.sync(devices);
      expect(second.applied, isFalse);
      expect(backend.applied, hasLength(1));
    });

    test('清空代理后下发 clear', () async {
      final backend = _FakeBackend();
      final service = DeviceProxyService(backend: backend);

      await service.sync([_device('a', proxy: '127.0.0.1:7890')]);
      final result = await service.sync([_device('a')]);

      expect(result.applied, isTrue);
      expect(backend.clearCalls, 1);
    });

    test('平台不支持时不触碰系统代理', () async {
      final backend = _FakeBackend(supported: false);
      final service = DeviceProxyService(backend: backend);

      final result = await service.sync([
        _device('a', proxy: '127.0.0.1:7890'),
      ]);

      expect(result.supported, isFalse);
      expect(result.applied, isFalse);
      expect(backend.applied, isEmpty);
      expect(backend.clearCalls, 0);
    });

    test('下发失败返回 error，下次同计划可重试', () async {
      final backend = _FakeBackend(applyError: StateError('boom'));
      final service = DeviceProxyService(backend: backend);
      final devices = [_device('a', proxy: '127.0.0.1:7890')];

      final failed = await service.sync(devices);
      expect(failed.error, isNotNull);
      expect(failed.applied, isFalse);

      backend.applyError = null;
      final retried = await service.sync(devices);
      expect(retried.applied, isTrue);
      expect(backend.applied, hasLength(1));
    });

    test('并发调用按调用顺序串行下发', () async {
      final backend = _FakeBackend();
      final service = DeviceProxyService(backend: backend);

      final first = service.sync([_device('a', proxy: '127.0.0.1:7890')]);
      final second = service.sync([_device('a', proxy: '127.0.0.1:7891')]);
      await Future.wait([first, second]);

      expect(backend.applied, [
        'http://127.0.0.1:7890>code.lemon.vin',
        'http://127.0.0.1:7891>code.lemon.vin',
      ]);
    });
  });
}
