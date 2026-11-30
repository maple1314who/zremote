import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zremote/l10n/app_localizations.dart';
import 'package:zremote/models/device.dart';
import 'package:zremote/state/proxy.dart';
import 'package:zremote/state/session_pool.dart';
import 'package:zremote/ui/device_proxy_page.dart';

class _StubDevices extends DeviceListNotifier {
  _StubDevices(this.devices);

  final List<RemoteDevice> devices;

  @override
  List<RemoteDevice> build() => devices;
}

RemoteDevice _device() => RemoteDevice(
  id: 'd1',
  baseUrl: 'https://code.lemon.vin',
  roomId: 'Room12345678',
  label: '测试设备',
  createdAt: DateTime(2026),
);

void main() {
  testWidgets('设备代理页展示设备与直连状态，非法地址就地校验', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceListProvider.overrideWith(() => _StubDevices([_device()])),
          deviceProxySupportedProvider.overrideWith((ref) async => true),
        ],
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DeviceProxyPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('测试设备'), findsOneWidget);
    expect(find.text('直连（未配置代理）'), findsOneWidget);

    await tester.tap(find.text('测试设备'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('device-proxy-field')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('device-proxy-field')),
      'ftp://bad:21',
    );
    await tester.tap(find.byKey(const Key('device-proxy-save')));
    await tester.pumpAndSettle();

    expect(find.text('代理地址格式不正确'), findsOneWidget);
  });

  testWidgets('已配置代理时展示规范化地址并提供清除入口', (tester) async {
    final device = RemoteDevice(
      id: 'd2',
      baseUrl: 'https://code.lemon.vin',
      roomId: 'Room12345678',
      label: '代理设备',
      createdAt: DateTime(2026),
      params: const {'proxy': 'socks5://127.0.0.1:1080'},
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceListProvider.overrideWith(() => _StubDevices([device])),
          deviceProxySupportedProvider.overrideWith((ref) async => true),
        ],
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DeviceProxyPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('socks5://127.0.0.1:1080'), findsOneWidget);
    await tester.tap(find.text('代理设备'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('device-proxy-clear')), findsOneWidget);
  });
}
