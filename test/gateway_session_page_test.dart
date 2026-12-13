import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mimivent_app/ble/mimivent_ble_manager.dart';
import 'package:mimivent_app/features/local_network/wifi_binding_and_nas_page.dart';
import 'package:mimivent_app/features/local_network/wifi_binding_store.dart';
import 'package:mimivent_app/transport/device_transport.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SessionBle extends MimiVentBleManager {
  String id = 'one';
  final first = Completer<DeviceResponse>();
  final reads = <String>[];
  @override
  bool get isConnected => connected;
  bool connected = true;
  bool updating = false;
  bool failStatus = false;
  @override
  bool get isOtaExclusive => updating;
  void update({bool? ota, bool? online}) {
    updating = ota ?? updating;
    connected = online ?? connected;
    notifyListeners();
  }

  @override
  String get connectedDeviceId => id;
  void switchDevice() {
    id = 'two';
    notifyListeners();
  }

  @override
  Future<DeviceResponse> requestWifi(Map<String, dynamic> request) async {
    final op = request['op'];
    reads.add('$id:$op');
    if (failStatus && op == 'wifi.mqtt.status') throw StateError('读取超时');
    if (id == 'one' && reads.length == 1) return first.future;
    return DeviceResponse(
        statusCode: 200,
        body: op == 'wifi.status'
            ? '{"deviceId":"two"}'
            : '{"configured":true,"connected":false,"serviceAuthRequired":true}');
  }
}

void main() {
  Future<_SessionBle> open(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(WifiBindingStore.channel, (call) async {
      expect(call.method, 'read');
      return '[]';
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(WifiBindingStore.channel, null));
    final ble = _SessionBle();
    await tester.pumpWidget(MaterialApp(home: WifiBindingAndNasPage(ble: ble)));
    await tester.pumpAndSettle();
    expect(ble.reads, ['one:wifi.mqtt.status']);
    addTearDown(ble.dispose);
    return ble;
  }

  void resume(WidgetTester tester) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }

  const online = DeviceResponse(
      statusCode: 200, body: '{"configured":true,"connected":true}');
  testWidgets('首轮读取未结束时多次回前台只读一轮，完成后允许下次刷新', (tester) async {
    final ble = await open(tester);
    resume(tester);
    await tester.pump();
    resume(tester);
    ble.first.complete(online);
    await tester.pumpAndSettle();
    expect(ble.reads, ['one:wifi.mqtt.status', 'one:wifi.status']);
    resume(tester);
    await tester.pumpAndSettle();
    expect(ble.reads.length, 4);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('读取期间进入升级独占，停止后续请求，退出后只刷新一次', (tester) async {
    final ble = await open(tester);
    ble.update(ota: true);
    ble.first.complete(online);
    await tester.pumpAndSettle();
    expect(ble.reads, ['one:wifi.mqtt.status']);
    ble.update(ota: false);
    await tester.pumpAndSettle();
    expect(ble.reads,
        ['one:wifi.mqtt.status', 'one:wifi.mqtt.status', 'one:wifi.status']);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('回前台读取失败时不再显示上一次的网关在线状态', (tester) async {
    final ble = await open(tester);
    ble.first.complete(online);
    await tester.pumpAndSettle();
    expect(find.textContaining('设备已连接网关'), findsOneWidget);
    ble.failStatus = true;
    resume(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('设备已连接网关'), findsNothing);
    expect(find.textContaining('尚未获取设备连接状态'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('同一蓝牙设备断开再连，旧回包不影响新会话', (tester) async {
    final ble = await open(tester);
    ble.update(online: false);
    ble.update(online: true);
    ble.first.complete(online);
    await tester.pumpAndSettle();
    expect(ble.reads,
        ['one:wifi.mqtt.status', 'one:wifi.mqtt.status', 'one:wifi.status']);
    expect(find.textContaining('需要重新配对'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('设备切换后丢弃延迟结果，回前台时只读刷新当前设备', (tester) async {
    final ble = await open(tester);
    ble.switchDevice();
    ble.first.complete(const DeviceResponse(
        statusCode: 200, body: '{"configured":true,"connected":true}'));
    await tester.pumpAndSettle();
    expect(find.textContaining('需要重新配对'), findsOneWidget);
    expect(find.textContaining('设备已连接网关'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(ble.reads, [
      'one:wifi.mqtt.status',
      'two:wifi.mqtt.status',
      'two:wifi.status',
      'two:wifi.mqtt.status',
      'two:wifi.status'
    ]);
    await tester.pumpWidget(const SizedBox());
  });
}
