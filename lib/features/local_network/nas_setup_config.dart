/// NAS 首次配置信息。MQTT 密码仅在扫码到蓝牙下发期间保留在内存中。
class NasSetupConfig {
  const NasSetupConfig({
    required this.host,
    required this.gatewayPort,
    required this.certificatePin,
    required this.mqttPort,
    required this.mqttUsername,
    required this.mqttPassword,
    this.mqttHost,
    this.mqttTls = false,
    this.serviceType = 'nas',
  });

  final String host;
  final int gatewayPort;
  final String certificatePin;
  final int mqttPort;
  final String mqttUsername;
  final String mqttPassword;
  final String? mqttHost;
  final bool mqttTls;
  final String serviceType;

  String get gatewayUrl => 'https://$host:$gatewayPort';

  static NasSetupConfig parse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        uri.scheme != 'mimivent' ||
        !{'nas', 'remote'}.contains(uri.host) ||
        uri.path.isNotEmpty ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('二维码不是有效的 MimiVent NAS 配置');
    }
    final query = uri.queryParametersAll;
    const requiredKeys = {
      'host',
      'gwPort',
      'pin',
      'mqttPort',
      'mqttUser',
      'mqttPass',
    };
    if (!requiredKeys.every((key) => query[key]?.length == 1)) {
      throw const FormatException('二维码配置字段缺失或重复，请从网关设置页重新生成');
    }
    if (query['mqttHost'] != null && query['mqttHost']!.length != 1 ||
        query['mqttTls'] != null && query['mqttTls']!.length != 1 ||
        (uri.host == 'remote' && query['mqttHost']?.length != 1)) {
      throw const FormatException('MQTT 地址或安全配置重复/缺失，请重新生成配置码');
    }
    final host = query['host']!.single.trim();
    final mqttHost = (query['mqttHost']?.single ?? host).trim();
    final gatewayPort = int.tryParse(query['gwPort']!.single);
    final mqttPort = int.tryParse(query['mqttPort']!.single);
    final pin = query['pin']!.single.toLowerCase();
    final username = query['mqttUser']!.single;
    final password = query['mqttPass']!.single;
    final hostPattern = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9.\-]{0,252}$');
    if (!hostPattern.hasMatch(host) || !hostPattern.hasMatch(mqttHost)) {
      throw const FormatException('网关或 MQTT 地址无效');
    }
    if (uri.host == 'remote') {
      final labels = mqttHost.split('.');
      final numeric = RegExp(r'^[0-9.]+$').hasMatch(mqttHost);
      if (mqttHost.length > 63 || labels.length < 2 || numeric ||
          mqttHost.toLowerCase().contains('.local') ||
          labels.any((label) => label.isEmpty || label.length > 63 ||
              label.startsWith('-') || label.endsWith('-'))) {
        throw const FormatException('远程 MQTT Broker 需要有效的公网域名');
      }
    }
    if (gatewayPort == null ||
        gatewayPort < 1 ||
        gatewayPort > 65535 ||
        mqttPort == null ||
        mqttPort < 1 ||
        mqttPort > 65535) {
      throw const FormatException('网关或 MQTT 端口无效');
    }
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(pin)) {
      throw const FormatException('证书指纹必须为 64 位 SHA-256');
    }
    if (username.trim().isEmpty || password.isEmpty) {
      throw const FormatException('MQTT 用户名或密码为空');
    }
    final serviceType = uri.host;
    final tlsValue = query['mqttTls']?.single;
    if (tlsValue != null && tlsValue != '0' && tlsValue != '1') {
      throw const FormatException('MQTT TLS 标记无效');
    }
    final mqttTls = tlsValue == '1' || serviceType == 'remote';
    if (serviceType == 'remote' && tlsValue == '0') {
      throw const FormatException('远程服务必须启用 MQTT TLS');
    }
    return NasSetupConfig(
      host: host,
      gatewayPort: gatewayPort,
      certificatePin: pin,
      mqttPort: mqttPort,
      mqttUsername: username,
      mqttPassword: password,
      mqttHost: mqttHost,
      mqttTls: mqttTls,
      serviceType: serviceType,
    );
  }
}
