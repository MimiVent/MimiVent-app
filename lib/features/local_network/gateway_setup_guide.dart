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
              Text('优先使用网关配置码', style: TextStyle(fontWeight: FontWeight.w700)),
              SizedBox(height: 4),
              Text(
                  '先连接设备蓝牙并完成 WiFi 配网，再扫码或导入图片。配置码包含密码，请勿公开分享。添加另一部手机请使用成员邀请。'),
              SizedBox(height: 12),
              Text('家庭 NAS：在同一局域网打开 https://NAS局域网IP:8444/setup 获取配置码。'),
              SizedBox(height: 12),
              Text('远程网关：请管理员在服务器生成远程配置码，安全传到手机，导入后删除图片。无需部署 NAS。'),
              SizedBox(height: 20),
              Text('手动配置 NAS'),
              SizedBox(height: 8),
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
