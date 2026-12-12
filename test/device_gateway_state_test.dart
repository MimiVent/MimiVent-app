import 'package:flutter_test/flutter_test.dart';
import 'package:mimivent_app/features/local_network/device_gateway_state.dart';

void main() {
  const ready = {'configured': true, 'connected': true};
  test('断开蓝牙后不显示上次的在线状态', () {
    expect(DeviceGatewayState.resolve(false, ready),
        DeviceGatewayState.disconnected);
  });
  test('缺失字段不会误报首次配置或在线', () {
    for (final value in [
      null,
      <String, bool>{},
      {'configured': true}
    ]) {
      expect(
          DeviceGatewayState.resolve(true, value), DeviceGatewayState.unknown);
    }
  });
  test('可区分未配置、连接中、已连接和授权暂停', () {
    expect(DeviceGatewayState.resolve(true, {'configured': false}),
        DeviceGatewayState.unconfigured);
    expect(DeviceGatewayState.resolve(true, {...ready, 'connected': false}),
        DeviceGatewayState.waiting);
    expect(
        DeviceGatewayState.resolve(true, ready), DeviceGatewayState.connected);
    expect(
        DeviceGatewayState.resolve(
            true, {...ready, 'connected': false, 'serviceAuthRequired': true}),
        DeviceGatewayState.authorizationRequired);
  });
}
