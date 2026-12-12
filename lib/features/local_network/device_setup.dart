import 'device_gateway_state.dart';

enum SetupTarget { bluetooth, nas, remote, unknown }

enum SetupNext { finish, wifi, scan, verify, retry }

/// 只读探测。未识别固件或连接变化时，不推断用户需要重新配置。
class DeviceSetup {
  const DeviceSetup(this.target, this.next, {this.wifi, this.gateway});
  final SetupTarget target;
  final SetupNext next;
  final bool? wifi;
  final DeviceGatewayState? gateway;

  static Future<DeviceSetup> probe({
    required Set<String> capabilities,
    required bool hasWifiService,
    required Future<Map<String, dynamic>> Function(String) read,
    required bool Function() current,
  }) async {
    const unknown = DeviceSetup(SetupTarget.unknown, SetupNext.retry);
    if (!current()) return unknown;
    if (!capabilities.contains('wifi.configure')) {
      return capabilities.contains('ble.control') && !hasWifiService
          ? const DeviceSetup(SetupTarget.bluetooth, SetupNext.finish)
          : unknown;
    }
    if (!hasWifiService || !capabilities.contains('wifi.mqtt.control')) {
      return unknown;
    }
    final mqtt = await read('wifi.mqtt.status');
    if (!current()) return unknown;
    final target = switch (mqtt['transport']) {
      'nas' => SetupTarget.nas,
      'remote' => SetupTarget.remote,
      _ => SetupTarget.unknown,
    };
    if (target == SetupTarget.unknown) return unknown;
    final network = await read('wifi.status');
    if (!current()) return unknown;
    final connected = switch (network['state']) {
      'connected' => network['connected'] != false,
      'disconnected' ||
      'failed' ||
      'interrupted' ||
      'unconfigured' ||
      'idle' =>
        false,
      null =>
        network['connected'] is bool ? network['connected'] as bool : null,
      _ => null,
    };
    final gateway = DeviceGatewayState.resolve(true, mqtt);
    final next = connected == null
        ? SetupNext.retry
        : !connected
            ? SetupNext.wifi
            : switch (gateway) {
                DeviceGatewayState.unconfigured ||
                DeviceGatewayState.authorizationRequired =>
                  SetupNext.scan,
                DeviceGatewayState.connected => SetupNext.verify,
                _ => SetupNext.retry,
              };
    return DeviceSetup(target, next, wifi: connected, gateway: gateway);
  }
}
