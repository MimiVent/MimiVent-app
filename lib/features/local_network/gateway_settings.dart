import 'package:flutter/material.dart';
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
    return ExpansionTile(
      key: const PageStorageKey('gateway-settings'),
      title: const Text('网络与网关设置'),
      subtitle: const Text('更换网络、导入配置或手动设置'),
      leading: const Icon(Icons.tune),
      children: [
        ListTile(
            title: const Text('导入网关配置码'),
            subtitle: const Text('扫描二维码或选择图片'),
            onTap: onScan),
        if (onWifi != null)
          ListTile(
              title: const Text('配置设备 WiFi'),
              subtitle: const Text('选择 2.4 GHz 网络'),
              onTap: onWifi),
        ListTile(
            title: Text(channel.action),
            subtitle: Text(channel == DeviceGatewayState.disconnected
                ? '请先在首页连接设备蓝牙。'
                : '手动填写设备的 MQTT 地址和账号。'),
            onTap: onBroker),
        ListTile(
            title: const Text('手机端网关'),
            subtitle: Text(address == null
                ? '设置 HTTPS 地址和证书指纹。'
                : enabled
                    ? address!
                    : '未启用 · $address'),
            onTap: onGateway),
        ListTile(
            title: const Text('通过已保存的网关绑定'),
            subtitle: const Text('需要连接设备蓝牙并已设置手机端网关。'),
            onTap: onBind),
        ListTile(title: const Text('如何获取配置码和连接参数？'), onTap: onHelp),
      ],
    );
  }
}
