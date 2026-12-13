import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mimivent_app/features/local_network/device_gateway_state.dart';
import 'package:mimivent_app/features/local_network/gateway_overview.dart';
import 'package:mimivent_app/features/local_network/gateway_settings.dart';

void main() {
  for (final scenario in [
    (DeviceGatewayState.disconnected, false, false, false, '扫描或导入配置码', 'scan'),
    (DeviceGatewayState.connected, true, false, false, '验证授权并读取状态', 'verify'),
    (DeviceGatewayState.connected, true, true, false, '使用邀请重新加入', 'join'),
    (DeviceGatewayState.waiting, false, false, true, '继续配置网关', 'retry'),
    (
      DeviceGatewayState.authorizationRequired,
      true,
      false,
      false,
      '扫描或导入配置码',
      'scan'
    ),
  ]) {
    final (channel, active, rejected, pending, label, expected) = scenario;
    testWidgets('小屏大字：$channel 主操作 $label', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final calls = <String>[];
      await tester.pumpWidget(MaterialApp(
          home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
              child: Scaffold(
                  body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: GatewayOverview(
                          device: active ? '12345678' : null,
                          channel: channel,
                          busy: false,
                          active: active,
                          rejected: rejected,
                          checking: false,
                          accessMessage: null,
                          pendingSetup: pending,
                          onScan: () => calls.add('scan'),
                          onJoin: () => calls.add('join'),
                          onRetry: () => calls.add('retry'),
                          onVerify: () => calls.add('verify')))))));
      expect(tester.takeException(), isNull);
      expect(calls, isEmpty);
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      expect(calls, [expected]);
    });
  }
  testWidgets('手动参数默认收起，展开不写入配置', (tester) async {
    var count = 0;
    void record() {
      count++;
    }

    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: GatewaySettings(
                    channel: DeviceGatewayState.connected,
                    address: 'https://example.test',
                    enabled: true,
                    onScan: record,
                    onWifi: record,
                    onBind: record,
                    onBroker: record,
                    onGateway: record,
                    onHelp: record)))));
    expect(find.text('手机端网关'), findsNothing);
    await tester.tap(find.text('网络与网关设置'));
    await tester.pumpAndSettle();
    expect(find.text('手机端网关'), findsOneWidget);
    expect(count, 0);
    await tester.tap(find.text('手机端网关'));
    expect(count, 1);
    expect(find.text('修改网关连接'), findsNothing);
    await tester.ensureVisible(find.text('高级设置'));
    await tester.tap(find.text('高级设置'));
    await tester.pumpAndSettle();
    expect(find.text('修改网关连接'), findsOneWidget);
    expect(count, 1);
  });
}
