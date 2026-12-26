import 'package:flutter/material.dart';

Future<void> showNasSetupGuide(BuildContext context) => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('首次配置需要准备什么'),
        content: const SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ExpansionTile(title: Text('已有设备 · 加入家庭'), children: [
                Text('请已授权手机在「设备管理 → 家庭成员 → 邀请其他手机」生成加入码。本机选择「我有加入码」，无需重新配网。')
              ]),
              ExpansionTile(title: Text('家庭 NAS'), children: [
                SelectableText(
                    '与 NAS 连接同一局域网，在浏览器打开 https://NAS局域网IP:8444/setup 获取配置码。连接设备蓝牙，完成 Wi-Fi 配网后导入。')
              ]),
              ExpansionTile(title: Text('远程服务器'), children: [
                Text('由服务器部署者生成远程配置码。连接设备蓝牙并配置 Wi-Fi 后导入图片，无需 NAS。')
              ]),
              SizedBox(height: 12),
              Text('配置码含有密码，请勿分享，导入后删除图片。'),
              ExpansionTile(title: Text('高级 · 手动配置 NAS'), children: [
                Text('1. NAS 局域网地址',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                SizedBox(height: 4),
                Text(
                    '先在 NAS 部署 MimiVent Gateway 和 MQTT Broker，并确认手机、NAS、设备在可互访的网络中。到飞牛网络设置查看网关 的局域网 IPv4。网关地址格式为 https://NAS-IP:8444；设备 MQTT 地址通常使用同一个 IP，端口 1883。不要使用 FN Connect 远程网址。'),
                SizedBox(height: 16),
                Text('2. HTTPS 证书指纹',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                SizedBox(height: 4),
                Text('在 NAS 的 MimiVent 部署目录执行（路径按实际安装位置调整）：'),
                SizedBox(height: 6),
                SelectableText(
                    'openssl x509 -in tls/cert.pem -outform DER | sha256sum'),
                SizedBox(height: 4),
                Text('复制输出的 64 位十六进制 SHA-256 值。'),
                SizedBox(height: 16),
                Text('3. MQTT 用户名和密码',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                SizedBox(height: 4),
                Text(
                    '从 NAS 部署配置的 .env 中取得 MQTT_USERNAME / MQTT_PASSWORD，并确认 Mosquitto 使用相同账号。它不是 NAS 管理员账号，也不要把密码发到公开 issue。App 通过蓝牙把凭据写入设备；App 本身不直接连接 Broker。'),
              ]),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('知道了')),
        ],
      ),
    );
