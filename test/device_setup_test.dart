import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mimivent_app/ble/mimivent_ble_manager.dart';
import 'package:mimivent_app/features/local_network/device_setup_page.dart';
import 'package:mimivent_app/transport/device_transport.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Device extends MimiVentBleManager {
  _Device(this.target);
  final String target;
  bool available = true;
  bool fail = false;
  String network = 'unconfigured';
  bool configured = false;
  bool online = false;
  final calls = <String>[];
  @override
  bool get isConnected => available;
  @override
  String get connectedDeviceId => 'test';
  @override
  String get connectedName => '测试设备';
  @override
  bool get hasWifiProvisioningService => target != 'ble';
  void simulateDisconnect() {
    available = false;
    notifyListeners();
  }

  @override
  Future<DeviceResponse> requestWifi(Map<String, dynamic> envelope) async {
    final op = envelope['op'] as String;
    calls.add(op);
    if (fail) throw StateError('连接失败');
    final body = switch (op) {
      'wifi.status' => {
          'state': network,
          if (network == 'failed') 'error': 'AUTH_FAILED',
          'deviceId': 'test',
          'ssid': 'test'
        },
      'wifi.mqtt.status' => {
          'transport': target,
          'configured': configured,
          'connected': online
        },
      _ => throw StateError('意外写入'),
    };
    return DeviceResponse(statusCode: 200, body: jsonEncode(body));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Future<void> show(WidgetTester t, _Device d) async {
    await t.pumpWidget(MaterialApp(
        home: DeviceSetupPage(ble: d, capabilities: {
      'ble.control',
      if (d.hasWifiProvisioningService) ...{
        'wifi.configure',
        'wifi.mqtt.control'
      }
    })));
    await t.pumpAndSettle();
  }

  Future<void> close(WidgetTester t, _Device d) async {
    await t.pumpWidget(const SizedBox());
    d.dispose();
    expect(d.calls.every((v) => v == 'wifi.status' || v == 'wifi.mqtt.status'),
        isTrue);
  }

  testWidgets('纯蓝牙版不请求网络接口', (t) async {
    final d = _Device('ble');
    await show(t, d);
    expect(find.text('蓝牙版'), findsOneWidget);
    expect(d.calls, isEmpty);
    expect(find.text('连接 WiFi'), findsNothing);
    await close(t, d);
  });
  for (final target in ['nas', 'remote']) {
    testWidgets('$target 联网后跳过配网并允许仅更换网络', (t) async {
      final d = _Device(target)..network = 'connected';
      await show(t, d);
      expect(find.text(target == 'nas' ? '家庭 NAS 版' : '远程版'), findsOneWidget);
      expect(find.text('扫描或导入配置码'), findsOneWidget);
      await t.ensureVisible(find.text('更换 WiFi'));
      await t.tap(find.text('更换 WiFi'));
      await t.pumpAndSettle();
      expect(find.text('使用当前网络'), findsOneWidget);
      expect(find.text('绑定此手机以启用 NAS MQTT 控制'), findsNothing);
      d.configured = true;
      d.online = true;
      await t.ensureVisible(find.text('使用当前网络'));
      await t.tap(find.text('使用当前网络'));
      await t.pumpAndSettle();
      expect(find.text('检查手机授权'), findsOneWidget);
      await close(t, d);
    });
  }
  testWidgets('读取失败后可以重试，断线后不对别的设备继续配置', (t) async {
    final d = _Device('remote')..fail = true;
    await show(t, d);
    expect(find.text('暂时无法读取设备状态'), findsOneWidget);
    d.fail = false;
    await t.tap(find.text('重新检查'));
    await t.pumpAndSettle();
    expect(find.text('连接 WiFi'), findsOneWidget);
    d.simulateDisconnect();
    await t.pumpAndSettle();
    expect(find.text('蓝牙连接已变化'), findsOneWidget);
    expect(find.text('连接 WiFi'), findsNothing);
    await close(t, d);
  });
  testWidgets('未知固件不猜测为 NAS', (t) async {
    final d = _Device('unknown');
    await show(t, d);
    expect(find.text('重新检查'), findsOneWidget);
    expect(d.calls, ['wifi.mqtt.status']);
    await close(t, d);
  });

  testWidgets('配网失败仍然可以重新选择网络', (t) async {
    final d = _Device('nas')..network = 'failed';
    await show(t, d);
    expect(find.text('连接 WiFi'), findsOneWidget);
    await close(t, d);
  });
}
