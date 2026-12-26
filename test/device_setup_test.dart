import 'dart:convert';
import 'package:mimivent_app/features/local_network/wifi_binding_store.dart';
import 'package:mimivent_app/features/wifi_provisioning/wifi_provisioning_page.dart';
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
  String? configureResult;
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
    if (op == 'wifi.configure' && configureResult != null) {
      network = configureResult!;
      return DeviceResponse(
          statusCode: 200, body: jsonEncode({'state': 'connecting'}));
    }
    final body = switch (op) {
      'wifi.status' => {
          'state': network,
          if (network == 'failed') 'error': 'AUTH_FAILED',
          'deviceId': 'a' * 32,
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
  for (final networkOnly in [true, false]) {
    testWidgets('蓝牙断开后停用配网和绑定，不能继续写入（仅联网 $networkOnly）', (t) async {
      final reads = <String>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(WifiBindingStore.channel,
          (call) async {
        reads.add(call.method);
        return '[]';
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(WifiBindingStore.channel, null));
      final d = _Device('nas')..network = 'connected';
      await t.pumpWidget(MaterialApp(
          home: WifiProvisioningPage(ble: d, networkOnly: networkOnly)));
      await t.pumpAndSettle();
      expect(reads, networkOnly ? isEmpty : equals(['read']));
      expect(find.text(networkOnly ? '使用当前网络' : '绑定这部手机'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      d.simulateDisconnect();
      await t.pumpAndSettle();
      expect(find.textContaining('蓝牙连接已变化'), findsOneWidget);
      expect(find.text('绑定这部手机'), findsNothing);
      expect(find.text('更换 WiFi'), findsNothing);
      await close(t, d);
    });
  }

  testWidgets('手动配网校验密码，失败后可原地重试，成功后仅联网模式不触发绑定', (t) async {
    t.view.physicalSize = const Size(320, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final d = _Device('remote')..configureResult = 'failed';
    await t.pumpWidget(MaterialApp(
        home: MediaQuery(
            data: const MediaQueryData(
                size: Size(320, 700), textScaler: TextScaler.linear(1.4)),
            child: WifiProvisioningPage(ble: d, networkOnly: true))));
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      await t.ensureVisible(find.text(label));
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }

    await tap('选择 WiFi 网络');
    await tap('找不到网络？手动输入');
    await t.enterText(find.byType(TextField), 'Home');
    await tap('使用此网络');
    await t.enterText(find.byType(TextField), 'short');
    await t.pump();
    expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, '连接此网络'))
            .onPressed,
        isNull);
    expect(d.calls, ['wifi.status']);
    await t.enterText(find.byType(TextField), 'test-only');
    await t.pump();
    await tap('连接此网络');
    expect(find.text('WiFi 连接失败'), findsOneWidget);
    expect(find.text('请核对 WiFi 密码后重试。'), findsOneWidget);
    expect(find.text('正在连接 WiFi…'), findsNothing);
    d.configureResult = 'connected';
    await tap('连接此网络');
    expect(d.calls, [
      'wifi.status',
      'wifi.configure',
      'wifi.status',
      'wifi.configure',
      'wifi.status'
    ]);
    await t.pumpWidget(const SizedBox());
    d.dispose();
  });
  testWidgets('读取本机绑定时按设备匹配，检查前授权丢失不自动重新绑定', (t) async {
    final d = _Device('nas')..network = 'connected';
    final messenger = t.binding.defaultBinaryMessenger;
    var id = 'b' * 32;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(WifiBindingStore.channel, (call) async {
      methods.add(call.method);
      return jsonEncode([
        {
          'version': 1,
          'deviceId': id,
          'tokenId': 'c' * 32,
          'token': 'x' * 43,
          'clientId': 'test',
          'bindingState': 'active'
        }
      ]);
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(WifiBindingStore.channel, null));
    await t.pumpWidget(MaterialApp(home: WifiProvisioningPage(ble: d)));
    await t.pumpAndSettle();
    expect(find.text('绑定这部手机'), findsOneWidget);
    id = 'a' * 32;
    await t.tap(find.byTooltip('刷新网络状态'));
    await t.pumpAndSettle();
    expect(find.text('绑定这部手机'), findsNothing);
    id = 'b' * 32;
    await t.tap(find.text('检查网关连接'));
    await t.pumpAndSettle();
    expect(find.text('未找到有效授权，请重新绑定。'), findsOneWidget);
    expect(find.text('绑定这部手机'), findsOneWidget);
    expect(methods, ['read', 'read', 'read']);
    await close(t, d);
  });

  testWidgets('联网设备将家庭加入与网关高级设置拆开展示，纯蓝牙版不展示', (t) async {
    final nas = _Device('nas')..network = 'unconfigured';
    await show(t, nas);
    expect(find.text('成员邀请与高级设置'), findsNothing);
    expect(find.text('我有加入码'), findsOneWidget);
    expect(find.text('网关高级设置'), findsOneWidget);
    await close(t, nas);

    final ble = _Device('ble');
    await show(t, ble);
    expect(find.text('我有加入码'), findsNothing);
    expect(find.text('网关高级设置'), findsNothing);
    await close(t, ble);
  });
}
