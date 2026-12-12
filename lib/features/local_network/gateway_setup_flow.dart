import 'nas_setup_config.dart';

/// 固定确认框打开时的操作范围。仅保存地址时，即使蓝牙中途连上也不写设备。
Future<void> runGatewaySetup({
  required NasSetupConfig config,
  required bool configureDevice,
  required bool Function() sameSession,
  required Future<Map<String, dynamic>> Function() readStatus,
  required Future<void> Function() saveGateway,
  required Future<void> Function() configure,
}) async {
  void checkSession() {
    if (!sameSession()) throw StateError('蓝牙连接已变化，请确认目标设备后重试');
  }

  if (configureDevice) {
    checkSession();
    final status = await readStatus();
    checkSession();
    final actual = status['transport'];
    if (actual == null && config.serviceType == 'remote') {
      throw StateError('设备未报告远程能力，请核对固件版本');
    }
    if (actual != null && actual != config.serviceType) {
      throw StateError('配置码与设备固件类型不符，请核对 NAS 或 Remote 版本');
    }
  }
  await saveGateway();
  if (!configureDevice) return;
  checkSession();
  await configure();
}

/// 老版 NAS 没有 configurationState。新版只接受已生效的连接。
bool mqttSetupReady(Map<String, dynamic>? status) =>
    status != null &&
    status['configured'] == true &&
    status['connected'] == true &&
    status['serviceAuthRequired'] != true &&
    (!status.containsKey('configurationState') ||
        status['configurationState'] == 'active');

/// 网关已接受请求也可能只返回历史快照。
bool freshGatewayState(int? code, Map<String, dynamic>? body,
        {required String deviceId, required String tokenId}) =>
    code == 200 &&
    body != null &&
    body['deviceId'] == deviceId &&
    body['appInstanceId'] == tokenId &&
    body['bindingState'] == 'active' &&
    body['stale'] == false &&
    body['stateFreshness'] == 'fresh';

/// 蓝牙断开时保留重试机会，换设备时清空仅存于内存的配置码。
class PendingGatewaySetup {
  NasSetupConfig? _config;
  String? _device;
  NasSetupConfig? get config => _config;

  void remember(NasSetupConfig value, String? device) {
    _config = value;
    _device = device;
  }

  void connectedTo(String? device) {
    if (device == null || _config == null) return;
    _device ??= device;
    if (device != _device) clear();
  }

  void clear() {
    _device = null;
    _config = null;
  }
}
