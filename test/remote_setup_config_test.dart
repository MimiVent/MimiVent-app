import 'package:flutter_test/flutter_test.dart';
import 'package:mimivent_app/features/local_network/nas_setup_config.dart';

void main() {
  final pin = List.filled(64, 'a').join();

  test('解析远程 Gateway 与独立 TLS Broker 配置', () {
    final config = NasSetupConfig.parse(
      'mimivent://remote?host=gateway.example.com&gwPort=8444&pin=$pin'
      '&mqttHost=mqtt.example.com&mqttPort=8883&mqttUser=mimivent'
      '&mqttPass=0123456789abcdef&mqttTls=1',
    );

    expect(config.serviceType, 'remote');
    expect(config.gatewayUrl, 'https://gateway.example.com:8444');
    expect(config.mqttHost, 'mqtt.example.com');
    expect(config.mqttPort, 8883);
    expect(config.mqttTls, isTrue);
  });

  test('NAS 旧二维码保持向后兼容', () {
    final config = NasSetupConfig.parse(
      'mimivent://nas?host=192.168.2.65&gwPort=8444&pin=$pin'
      '&mqttPort=1883&mqttUser=mimivent&mqttPass=0123456789abcdef',
    );

    expect(config.serviceType, 'nas');
    expect(config.mqttHost, '192.168.2.65');
    expect(config.mqttTls, isFalse);
  });

  test('远程二维码不接受 IP Broker 或缺失 Broker 主机', () {
    expect(
      () => NasSetupConfig.parse(
        'mimivent://remote?host=gateway.example.com&gwPort=8444&pin=$pin'
        '&mqttHost=192.168.2.16&mqttPort=8883&mqttUser=mimivent'
        '&mqttPass=0123456789abcdef',
      ),
      throwsFormatException,
    );
    expect(
      () => NasSetupConfig.parse(
        'mimivent://remote?host=gateway.example.com&gwPort=8444&pin=$pin'
        '&mqttPort=8883&mqttUser=mimivent&mqttPass=0123456789abcdef',
      ),
      throwsFormatException,
    );
  });
}
