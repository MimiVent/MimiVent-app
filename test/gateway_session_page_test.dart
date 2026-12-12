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
  bool get isConnected => true;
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
    if (id == 'one') return first.future;
    return DeviceResponse(
        statusCode: 200,
        body: op == 'wifi.status'
            ? '{"deviceId":"two"}'
            : '{"configured":true,"connected":false,"serviceAuthRequired":true}');
  }
}

void main() {
  testWidgets('设备切换后丢弃延迟结果，回前台时只读刷新当前设备', (tester) async {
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
    ble.dispose();
  });
}
