import 'gateway_setup_flow.dart';

/// 只表达设备到网关的连接，不据此推断本机是否已有控制权限。
enum DeviceGatewayState {
  disconnected('连接设备蓝牙后可检查网关配置。', '检查网关连接'),
  unknown('尚未获取设备连接状态，点下方按钮重新检查。', '检查并配置网关'),
  unconfigured('设备尚未配置网关。', '配置网关连接'),
  authorizationRequired('设备已暂停连接，需要重新配对。请重新导入网关配置。', '检查网关配置'),
  trial('正在验证新网关，原连接暂时保留。', '检查网关配置'),
  rolledBack('新网关未通过验证，请检查地址和账号后重试。', '重新配置网关'),
  waiting('已保存配置，等待设备连接网关。', '检查网关配置'),
  connected('设备已连接网关。手机授权需单独验证。', '修改网关连接');

  const DeviceGatewayState(this.message, this.action);
  final String message;
  final String action;

  static DeviceGatewayState resolve(
      bool bleConnected, Map<String, dynamic>? status) {
    if (!bleConnected) return disconnected;
    if (status?['configurationState'] == 'rolled_back') return rolledBack;
    if (status?['configurationState'] == 'trial') return trial;
    if (status?['configured'] == false) return unconfigured;
    if (status?['configured'] != true) return unknown;
    if (status?['serviceAuthRequired'] == true) return authorizationRequired;
    return switch (status?['connected']) {
      true => mqttSetupReady(status) ? connected : unknown,
      false => waiting,
      _ => unknown,
    };
  }
}
