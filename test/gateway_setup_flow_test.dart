import 'package:flutter_test/flutter_test.dart';
import 'package:mimivent_app/features/local_network/gateway_setup_flow.dart';
import 'package:mimivent_app/features/local_network/nas_setup_config.dart';

void main() {
  final steps = <String>[];
  setUp(steps.clear);
  Future<void> run(
          {String? transport = 'remote',
          bool configure = true,
          int? disconnectAt,
          bool failSave = false}) =>
      runGatewaySetup(
        config: const NasSetupConfig(
            host: 'example.invalid',
            gatewayPort: 443,
            certificatePin: '',
            mqttPort: 8883,
            mqttUsername: '',
            mqttPassword: '',
            serviceType: 'remote'),
        configureDevice: configure,
        sameSession: () => steps.length != disconnectAt,
        readStatus: () async {
          steps.add('read');
          return {'transport': transport};
        },
        saveGateway: () async {
          steps.add('save');
          if (failSave) throw StateError('write');
        },
        configure: () async {
          steps.add('configure');
        },
      );
  test('远程配置先核对再保存和下发', () async {
    await run();
    expect(steps, ['read', 'save', 'configure']);
  });
  test('只保存不自动写设备', () async {
    await run(configure: false);
    expect(steps, ['save']);
  });
  for (final transport in ['nas', null]) {
    test('远程配置遇到 $transport 不覆盖网关', () async {
      await expectLater(run(transport: transport), throwsStateError);
      expect(steps, ['read']);
    });
  }
  for (final n in [0, 1, 2]) {
    test('第 $n 步蓝牙会话失效后停止', () async {
      await expectLater(run(disconnectAt: n), throwsStateError);
      expect(steps, ['read', 'save'].take(n));
    });
  }
  test('保存失败不写设备', () async {
    await expectLater(run(failSave: true), throwsStateError);
    expect(steps, ['read', 'save']);
  });
  test('试用、回退和未知状态不得复用旧连接判定成功', () {
    const ready = {'configured': true, 'connected': true};
    for (final state in [
      'trial',
      'rolled_back',
      'unconfigured',
      'other',
      null
    ]) {
      expect(mqttSetupReady({...ready, 'configurationState': state}), isFalse);
    }
    expect(mqttSetupReady(ready), isTrue);
    expect(mqttSetupReady({...ready, 'configurationState': 'active'}), isTrue);
    expect(mqttSetupReady({...ready, 'serviceAuthRequired': true}), isFalse);
  });

  test('验证成功必须同时匹配当前设备、手机和实时状态', () {
    const data = {
      'deviceId': 'd',
      'appInstanceId': 'p',
      'bindingState': 'active',
      'stale': false,
      'stateFreshness': 'fresh'
    };
    bool valid(Map<String, dynamic> body) =>
        freshGatewayState(200, body, deviceId: 'd', tokenId: 'p');
    expect(valid(data), isTrue);
    for (final diff in [
      {'deviceId': 'other'},
      {'appInstanceId': 'other'},
      {'stale': true},
      {'stateFreshness': 'cached_unconfirmed'},
      {'bindingState': 'revoked'}
    ]) {
      expect(valid({...data, ...diff}), isFalse);
    }
  });

  const config = NasSetupConfig(
      host: 'example.invalid',
      gatewayPort: 8444,
      certificatePin: '',
      mqttPort: 1883,
      mqttUsername: '',
      mqttPassword: '');
  test('暂存配置仅允许原设备断线重连', () {
    final pending = PendingGatewaySetup()..remember(config, 'A');
    pending.connectedTo(null);
    pending.connectedTo('A');
    expect(pending.config, same(config));
    pending.connectedTo('B');
    expect(pending.config, isNull);
    pending.connectedTo('A');
    expect(pending.config, isNull);
  });
  test('离线导入的配置码关联首次连接设备', () {
    final pending = PendingGatewaySetup()..remember(config, null);
    pending.connectedTo('A');
    expect(pending.config, same(config));
    pending.connectedTo('B');
    expect(pending.config, isNull);
  });
}
