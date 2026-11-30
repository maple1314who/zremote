import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zremote/l10n/app_localizations.dart';
import 'package:zremote/models/device.dart';
import 'package:zremote/state/proxy.dart';
import 'package:zremote/state/session_pool.dart';
import 'package:zremote/services/device_proxy.dart';
import 'package:zremote/ui/device_proxy_page.dart';

class _StubDevices extends DeviceListNotifier {
  _StubDevices(this.devices);

  final List<RemoteDevice> devices;

  @override
  List<RemoteDevice> build() => devices;
}

Widget _app(List<RemoteDevice> devices) => ProviderScope(
  overrides: [
    deviceListProvider.overrideWith(() => _StubDevices(devices)),
    deviceProxySupportedProvider.overrideWith((ref) async => true),
  ],
  child: const MaterialApp(
    locale: Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: DeviceProxyPage(),
  ),
);

void main() {
  testWidgets('设备代理页展示直连状态，表单校验主机与端口', (tester) async {
    final device = RemoteDevice(
      id: 'd1',
      baseUrl: 'https://code.lemon.vin',
      roomId: 'Room12345678',
      label: '测试设备',
      createdAt: DateTime(2026),
    );
    await tester.pumpWidget(_app([device]));
    await tester.pumpAndSettle();

    expect(find.text('测试设备'), findsOneWidget);
    expect(find.text('直连（未配置代理）'), findsOneWidget);

    await tester.tap(find.text('测试设备'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('device-proxy-host')), findsOneWidget);

    await tester.tap(find.byKey(const Key('device-proxy-save')));
    await tester.pumpAndSettle();
    expect(find.text('请填写代理主机'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('device-proxy-host')),
      '127.0.0.1',
    );
    await tester.enterText(find.byKey(const Key('device-proxy-port')), '0');
    await tester.tap(find.byKey(const Key('device-proxy-save')));
    await tester.pumpAndSettle();
    expect(find.text('端口需在 1–65535 之间'), findsOneWidget);
  });

  testWidgets('已配置认证代理展示打码地址并提供清除入口', (tester) async {
    final device = RemoteDevice(
      id: 'd2',
      baseUrl: 'https://code.lemon.vin',
      roomId: 'Room12345678',
      label: '代理设备',
      createdAt: DateTime(2026),
      params: const {
        kDeviceProxyParamKey: 'socks5://127.0.0.1:1080',
        kDeviceProxyUserParamKey: 'u',
        kDeviceProxyPassParamKey: 'p',
      },
    );
    await tester.pumpWidget(_app([device]));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('socks5://u:***@127.0.0.1:1080'),
      findsOneWidget,
    );

    await tester.tap(find.text('代理设备'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('device-proxy-clear')), findsOneWidget);
    final hostField = tester.widget<TextField>(
      find.byKey(const Key('device-proxy-host')),
    );
    expect(hostField.controller?.text, '127.0.0.1');
    final portField = tester.widget<TextField>(
      find.byKey(const Key('device-proxy-port')),
    );
    expect(portField.controller?.text, '1080');
  });
}
