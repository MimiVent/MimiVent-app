import 'package:flutter/material.dart';
import '../../shared/widgets/app_tiles.dart';
import 'device_gateway_state.dart';

class GatewaySettings extends StatelessWidget {
  const GatewaySettings({
    super.key,
    required this.channel,
    required this.address,
    required this.enabled,
    required this.onScan,
    required this.onWifi,
    required this.onBind,
    required this.onBroker,
    required this.onGateway,
    required this.onHelp,
  });

  final DeviceGatewayState channel;
  final String? address;
  final bool enabled;
  final VoidCallback? onScan, onWifi, onBind, onBroker, onGateway;
  final VoidCallback onHelp;

  @override
  Widget build(BuildContext context) {
    return AppExpansionTile(
      key: const PageStorageKey('gateway-settings'),
      title: const Text('网络与网关设置'),
      subtitle: const Text('导入配置码或修改网关'),
      leading: const Icon(Icons.tune),
      children: [
        AppListTile(
            title: const Text('导入网关配置码'),
            subtitle: const Text('扫描二维码或选择图片'),
            onTap: onScan),
        AppListTile(title: const Text('如何获取配置码和连接参数？'), onTap: onHelp),
        if (onWifi != null)
          AppListTile(
              title: const Text('更换设备 Wi-Fi'),
              subtitle: const Text('需在设备附近连接蓝牙，选择 2.4 GHz 网络'),
              onTap: onWifi),
        AppListTile(
            title: const Text('手机端网关'),
            subtitle: Text(address == null
                ? '还没有设置网关地址'
                : enabled
                    ? address!
                    : '未启用 · $address'),
            onTap: onGateway),
        AppListTile(
            title: const Text('使用已保存的网关绑定'),
            subtitle: Text(address == null
                ? '请先设置手机端网关'
                : channel == DeviceGatewayState.disconnected
                    ? '请先连接设备蓝牙'
                    : '通过蓝牙确认设备身份'),
            onTap: onBind),
        AppExpansionTile(
            key: const PageStorageKey('gateway-manual'),
            title: const Text('高级设置'),
            children: [
              AppListTile(
                  title: Text(channel == DeviceGatewayState.disconnected
                      ? '配置设备 MQTT（需蓝牙）'
                      : channel.action),
                  subtitle: Text(channel == DeviceGatewayState.disconnected
                      ? '请先在首页连接设备蓝牙。'
                      : '手动填写设备的 MQTT 地址和账号。'),
                  onTap: onBroker),
            ]),
      ],
    );
  }
}
