import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zremote/models/device.dart';
import 'package:zremote/services/device_proxy.dart';

RemoteDevice _device(
  String id, {
  String baseUrl = 'https://code.lemon.vin',
  String? proxy,
  String? user,
  String? pass,
  bool unsupported = false,
}) {
  final params = <String, String>{};
  if (proxy != null) params[kDeviceProxyParamKey] = proxy;
  if (user != null) params[kDeviceProxyUserParamKey] = user;
  if (pass != null) params[kDeviceProxyPassParamKey] = pass;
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
  _FakeBackend({
    this.supported = true,
    this.applyError,
    this.authUnsupported = false,
  });

  final bool supported;
  Object? applyError;
  final bool authUnsupported;
  final List<String> applied = [];
  int clearCalls = 0;

  @override
  Future<bool> isSupported() async => supported;

  @override
  String signatureFor(DeviceProxyPlan plan) => plan.signatureFor(ios: false);

  @override
  Future<ProxyApplyResult> apply(DeviceProxyPlan plan) async {
    final error = applyError;
    if (error != null) throw error;
    applied.add(plan.signatureFor(ios: false));
    return ProxyApplyResult(authUnsupported: authUnsupported);
  }

  @override
  Future<void> clear() async {
    clearCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ProxyEndpoint.tryParse', () {
    test('host:port 默认 http 并规范化', () {
      final endpoint = ProxyEndpoint.tryParse(' 127.0.0.1:7890 ')!;
      expect(endpoint.scheme, 'http');
      expect(endpoint.host, '127.0.0.1');
      expect(endpoint.port, 7890);
      expect(endpoint.url, 'http://127.0.0.1:7890');
      expect(endpoint.hasCredentials, isFalse);
    });

    test('端口可省略，按协议取默认值', () {
      expect(ProxyEndpoint.tryParse('http://proxy.example')?.port, 80);
      expect(ProxyEndpoint.tryParse('https://proxy.example')?.port, 443);
      expect(ProxyEndpoint.tryParse('socks5://proxy.example')?.port, 1080);
      expect(ProxyEndpoint.tryParse('socks://proxy.example')?.port, 1080);
      expect(ProxyEndpoint.tryParse('socks://proxy.example')?.scheme, 'socks5');
    });

    test('解析用户名密码（百分号解码）', () {
      final endpoint = ProxyEndpoint.tryParse(
        'http://user:p%40ss@proxy.example:8080',
      )!;
      expect(endpoint.username, 'user');
      expect(endpoint.password, 'p@ss');
      expect(endpoint.hasCredentials, isTrue);
      expect(endpoint.url, 'http://proxy.example:8080');
      expect(endpoint.displayUrl, contains('user:***@'));
      expect(endpoint.toString(), isNot(contains('p@ss')));
    });

    test('无 scheme 时也能带用户名密码', () {
      final endpoint = ProxyEndpoint.tryParse('user:pass@host:8080')!;
      expect(endpoint.scheme, 'http');
      expect(endpoint.username, 'user');
      expect(endpoint.password, 'pass');
      expect(endpoint.port, 8080);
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
        'http://host:0',
        'http://host:70000',
        'http://host:port',
        'http://host:80/path',
        'http://host:80?x=1',
        'http://host:80#frag',
        'http://:pass@host:80',
        'ftp://host:21',
      ]) {
        expect(ProxyEndpoint.tryParse(raw), isNull, reason: '应拒绝 "$raw"');
      }
    });
  });

  group('ProxyEndpoint.tryCreate', () {
    test('分字段创建并补默认端口', () {
      final http = ProxyEndpoint.tryCreate(
        scheme: 'HTTP',
        host: ' 127.0.0.1 ',
      )!;
      expect(http.scheme, 'http');
      expect(http.host, '127.0.0.1');
      expect(http.port, 80);

      final socks = ProxyEndpoint.tryCreate(
        scheme: 'socks5',
        host: '10.0.0.2',
        username: ' u ',
        password: 'p',
      )!;
      expect(socks.port, 1080);
      expect(socks.username, 'u');
      expect(socks.password, 'p');
    });

    test('IPv6 主机去掉方括号', () {
      final endpoint = ProxyEndpoint.tryCreate(
        scheme: 'http',
        host: '[::1]',
        port: '8080',
      )!;
      expect(endpoint.host, '::1');
      expect(endpoint.port, 8080);
      expect(endpoint.url, 'http://[::1]:8080');
    });

    test('拒绝非法字段', () {
      expect(ProxyEndpoint.tryCreate(scheme: 'http', host: ''), isNull);
      expect(ProxyEndpoint.tryCreate(scheme: 'http', host: 'bad host'), isNull);
      expect(
        ProxyEndpoint.tryCreate(scheme: 'http', host: 'h', port: '0'),
        isNull,
      );
      expect(
        ProxyEndpoint.tryCreate(scheme: 'http', host: 'h', port: '65536'),
        isNull,
      );
      expect(
        ProxyEndpoint.tryCreate(scheme: 'http', host: 'h', port: 'abc'),
        isNull,
      );
      expect(ProxyEndpoint.tryCreate(scheme: 'socks4', host: 'h'), isNull);
      expect(
        ProxyEndpoint.tryCreate(scheme: 'http', host: 'h', password: 'p'),
        isNull,
      );
    });
  });

  group('deviceProxyEndpointOf', () {
    test('合并地址与分离存放的认证信息', () {
      final device = _device(
        'a',
        proxy: 'http://127.0.0.1:7890',
        user: 'u',
        pass: 'p',
      );
      final endpoint = deviceProxyEndpointOf(device)!;
      expect(endpoint.hasCredentials, isTrue);
      expect(endpoint.username, 'u');
      expect(endpoint.password, 'p');
      expect(endpoint.displayUrl, contains('u:***@'));
    });

    test('兼容旧地址里的 userinfo，分离字段优先', () {
      final legacy = deviceProxyEndpointOf(
        _device('a', proxy: 'http://old:old@127.0.0.1:7890'),
      )!;
      expect(legacy.username, 'old');
      expect(legacy.password, 'old');

      final overridden = deviceProxyEndpointOf(
        _device(
          'a',
          proxy: 'http://old:old@127.0.0.1:7890',
          user: 'new',
          pass: 'n',
        ),
      )!;
      expect(overridden.username, 'new');
      expect(overridden.password, 'n');
    });
  });

  group('DeviceProxyPlan', () {
    test('同一代理+同一凭据合并域名，不同凭据分组', () {
      final plan = DeviceProxyPlan.fromDevices([
        _device('a', proxy: '127.0.0.1:7890', user: 'u', pass: 'p1'),
        _device(
          'b',
          baseUrl: 'https://b.example',
          proxy: '127.0.0.1:7890',
          user: 'u',
          pass: 'p2',
        ),
        _device('c', proxy: '127.0.0.1:7890', user: 'u', pass: 'p1'),
      ], activeDeviceId: 'a');

      expect(plan.groups, hasLength(2));
      expect(
        plan.groups.map((g) => g.endpoint.password),
        containsAll(['p1', 'p2']),
      );
      expect(plan.androidGroup?.endpoint.password, 'p1');
    });

    test('忽略旧记录、非法地址与空域名', () {
      final plan = DeviceProxyPlan.fromDevices([
        _device('old', proxy: '127.0.0.1:7890', unsupported: true),
        _device('bad', proxy: 'http://host:port'),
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

    test('改密码会改变签名（触发重新下发）', () {
      String signature(String password) => DeviceProxyPlan.fromDevices([
        _device('a', proxy: 'http://h:8080', user: 'u', pass: password),
      ]).signatureFor(ios: false);

      expect(signature('p1'), isNot(signature('p2')));
    });

    test('空计划的签名固定为 direct', () {
      final plan = DeviceProxyPlan.fromDevices(const []);
      expect(plan.isEmpty, isTrue);
      expect(plan.signatureFor(ios: true), 'direct');
      expect(plan.signatureFor(ios: false), 'direct');
      expect(androidProxyAuthUnsupported(plan), isFalse);
    });

    test('Android 认证判定只看生效组', () {
      final auth = DeviceProxyPlan.fromDevices([
        _device('a', proxy: 'http://h:8080', user: 'u', pass: 'p'),
      ]);
      expect(androidProxyAuthUnsupported(auth), isTrue);

      final noAuth = DeviceProxyPlan.fromDevices([
        _device('a', proxy: 'http://h:8080'),
      ]);
      expect(androidProxyAuthUnsupported(noAuth), isFalse);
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

    test('认证不受支持时如实返回并去重', () async {
      final backend = _FakeBackend(authUnsupported: true);
      final service = DeviceProxyService(backend: backend);
      final devices = [
        _device('a', proxy: '127.0.0.1:7890', user: 'u', pass: 'p'),
      ];

      final first = await service.sync(devices);
      expect(first.applied, isTrue);
      expect(first.authUnsupported, isTrue);

      final second = await service.sync(devices);
      expect(second.applied, isFalse);
      expect(second.authUnsupported, isTrue);
      expect(backend.applied, hasLength(1));
    });

    test('并发调用按调用顺序串行下发', () async {
      final backend = _FakeBackend();
      final service = DeviceProxyService(backend: backend);

      final first = service.sync([_device('a', proxy: '127.0.0.1:7890')]);
      final second = service.sync([_device('a', proxy: '127.0.0.1:7891')]);
      await Future.wait([first, second]);

      expect(backend.applied, [
        'http|127.0.0.1|7890||>code.lemon.vin',
        'http|127.0.0.1|7891||>code.lemon.vin',
      ]);
    });
  });

  test('iOS 通道下发携带认证字段', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(kIosWebViewProxyChannel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(kIosWebViewProxyChannel, null),
    );

    final backend = IosDeviceProxyBackend();
    await backend.apply(
      DeviceProxyPlan.fromDevices([
        _device('a', proxy: 'socks5://127.0.0.1:1080', user: 'u', pass: 'p@ss'),
      ]),
    );

    expect(calls, hasLength(1));
    expect(calls.single.method, 'apply');
    final args = calls.single.arguments as Map<Object?, Object?>;
    final configs = args['configs'] as List<Object?>;
    final config = configs.single as Map<Object?, Object?>;
    expect(config['scheme'], 'socks5');
    expect(config['host'], '127.0.0.1');
    expect(config['port'], 1080);
    expect(config['username'], 'u');
    expect(config['password'], 'p@ss');
    expect((config['domains'] as List<Object?>).single, 'code.lemon.vin');
  });
}
