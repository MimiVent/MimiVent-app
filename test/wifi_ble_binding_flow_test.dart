import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mimivent_app/ble/mimivent_ble_manager.dart';
import 'package:mimivent_app/features/local_network/nas_gateway_transport.dart';
import 'package:mimivent_app/features/local_network/nas_gateway_models.dart';
import 'package:mimivent_app/features/local_network/wifi_binding.dart';
import 'package:mimivent_app/features/local_network/wifi_binding_controller.dart';
import 'package:mimivent_app/features/local_network/wifi_binding_store.dart';
import 'package:mimivent_app/transport/device_transport.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _deviceId = '0123456789abcdef0123456789abcdef';
const _serviceId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _credentialId = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const _oldCredentialId = 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee';
const _appInstanceId = 'cccccccccccccccccccccccccccccccc';
final _serviceToken = List.filled(43, 'T').join();
final _appToken = List.filled(43, 'P').join();
const _setupId = '11111111-2222-3333-4444-555555555555';
const _setupSecret = 'sssssssssssssssssssssssssssssssssssssssssss';
const _sessionToken = 'kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk';

class _Ble extends MimiVentBleManager {
  _Ble();

  final List<Map<String, dynamic>> requests = [];
  bool activated = false;
  bool confirmed = false;
  String? activeCredential;

  @override
  Future<DeviceResponse> requestWifi(Map<String, dynamic> envelope) async {
    requests.add(Map<String, dynamic>.from(envelope));
    final op = envelope['op'];
    final result = switch (op) {
      'wifi.status' => {
          'connected': true,
          'deviceId': _deviceId,
          'ip': '192.168.2.5',
          'wifiReadAvailable': false,
        },
      'wifi.service.status' => {
          'deviceId': _deviceId,
          'state': activated ? 'active' : 'unconfigured',
          if (activated) 'serviceId': _serviceId,
          if (activated) 'credentialId': activeCredential ?? _oldCredentialId,
          if (activated) 'authRevision': 1,
          if (activated && !confirmed) 'candidateTransactionId': _setupId,
          if (activated && !confirmed) 'candidateCredentialId': _credentialId,
          if (activated && !confirmed) 'candidateState': 'activated',
        },
      'wifi.service.begin' => {
          'deviceId': _deviceId,
          'serviceId': envelope['serviceId'],
          'credentialId': _credentialId,
          'token': _serviceToken,
          'authRevision': 1,
          'transactionId': envelope['transactionId'],
          'state': 'pending',
        },
      'wifi.service.activate' => {'state': 'active'},
      'wifi.service.confirm' => {'state': 'confirmed'},
      'wifi.service.cancel' => {'state': 'cancelled'},
      _ => {'ok': true},
    };
    if (op == 'wifi.service.activate') activated = true;
    if (op == 'wifi.service.confirm') {
      confirmed = true;
      activeCredential = _credentialId;
    }
    return DeviceResponse(statusCode: 200, body: jsonEncode(result));
  }
}

class _Store extends WifiBindingStore {
  List<WifiBinding> records = [];
  final Map<String, dynamic> pending = {};

  @override
  Future<List<WifiBinding>> load() async => List.of(records);

  @override
  Future<void> save(List<WifiBinding> values) async {
    records = List.of(values);
  }

  @override
  Future<List<Map<String, dynamic>>> loadPendingSetups() async =>
      pending.values.map((value) => Map<String, dynamic>.from(value)).toList();

  @override
  Future<void> savePendingSetup(Map<String, dynamic> setup) async {
    pending[setup['deviceId'] as String] = Map<String, dynamic>.from(setup);
  }

  @override
  Future<void> clearPendingSetup(String deviceId) async {
    pending.remove(deviceId);
  }
}

class _Gateway extends NasGatewayTransport {
  final probes = <int?>[];

  @override
  Future<NasGatewayHttpResult?> tryReadState(WifiBinding binding) async {
    final code = probes.removeAt(0);
    return code == null
        ? null
        : NasGatewayHttpResult(code, {'deviceId': binding.deviceId});
  }

  bool denyAppList = false;
  bool failResetOnce = false;
  bool? receipt = false;
  int resetCalls = 0;

  @override
  Future<Map<String, String>> loadConfig() async =>
      {'url': 'https://gateway', 'certificatePin': 'a' * 64};

  @override
  Future<bool?> resetReceipt(WifiBinding binding, String requestId) async =>
      receipt;

  @override
  Future<Map<String, dynamic>> listApps(WifiBinding binding) async {
    if (denyAppList) {
      throw const NasGatewayException('AUTH_REQUIRED', '授权失效');
    }
    return {};
  }

  @override
  Future<bool> resetDeviceAuth(WifiBinding binding, {String? requestId}) async {
    resetCalls++;
    if (failResetOnce) {
      failResetOnce = false;
      return false;
    }
    return true;
  }

  String? savedCredential;
  String? savedToken;
  bool completed = false;
  int verifyCalls = 0;
  int saveCalls = 0;
  int openCalls = 0;
  int beginCalls = 0;
  bool failCompleteOnce = false;
  bool missingStagedOnce = false;
  bool failResumeInvalid = false;

  @override
  Future<Map<String, dynamic>> openSetupWindow({String? setupSecret}) async {
    openCalls++;
    return {
      'setupId': _setupId,
      'setupSecret': _setupSecret,
      'expiresAt': DateTime.now().millisecondsSinceEpoch + 300000,
    };
  }

  @override
  Future<Map<String, dynamic>> createSetupSession({
    required String setupId,
    required String setupSecret,
    required String appInstanceId,
  }) async {
    expect(setupId, _setupId);
    expect(setupSecret, _setupSecret);
    expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(appInstanceId), isTrue);
    return {'setupId': setupId, 'sessionToken': _sessionToken};
  }

  @override
  Future<Map<String, dynamic>> resumeSetupSession({
    required String setupId,
    required String sessionToken,
  }) async {
    if (failResumeInvalid) {
      throw const NasGatewayException('SETUP_SESSION_INVALID', '会话已作废');
    }
    return {
      'setupId': setupId,
      'sessionToken': sessionToken,
      'stage': 'pending_device'
    };
  }

  @override
  Future<Map<String, dynamic>> saveServiceCredential({
    required String setupId,
    required String sessionToken,
    required String deviceId,
    required String credentialId,
    required String token,
  }) async {
    saveCalls++;
    expect(sessionToken, _sessionToken);
    expect(deviceId, _deviceId);
    savedCredential = credentialId;
    savedToken = token;
    return {'stage': 'pending_device'};
  }

  @override
  Future<Map<String, dynamic>> verifySetup({
    required String setupId,
    required String sessionToken,
  }) async {
    verifyCalls++;
    if (missingStagedOnce) {
      missingStagedOnce = false;
      throw const NasGatewayException('SERVICE_NOT_STAGED', 'not staged');
    }
    return {'verified': true, 'stage': 'verified'};
  }

  @override
  Future<Map<String, dynamic>> completeSetup({
    required String setupId,
    required String sessionToken,
  }) async {
    if (failCompleteOnce) {
      failCompleteOnce = false;
      throw StateError('gateway temporarily unavailable');
    }
    completed = true;
    return {
      'stage': 'completed',
      'appInstanceId': _appInstanceId,
      'appToken': _appToken,
      'role': 'admin',
    };
  }

  @override
  Future<Map<String, dynamic>> cancelSetup({
    required String setupId,
    required String sessionToken,
    bool devicePendingCancelled = false,
  }) async =>
      {'stage': 'cancelled'};
}

class _Controller extends WifiBindingController {
  _Controller(super.ble, _Store store, _Gateway gateway)
      : super(store: store, gatewayTransport: gateway);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('同一设备重连后旧操作不能继续下发配置', () async {
    final ble = _Ble();
    var session = 1;
    final controller =
        WifiBindingController(ble, sessionVersion: () => session);
    addTearDown(controller.dispose);
    await controller.run(() async {
      await controller.request('wifi.status');
      session++;
      await controller.request('wifi.mqtt.configure');
    });
    expect(ble.requests.map((r) => r['op']), ['wifi.status']);
    expect(controller.error, contains('蓝牙连接已变化'));
    await controller.run(() async {
      await controller.request('wifi.status');
    });
    expect(controller.error, isNull);
    expect(ble.requests, hasLength(2));
  });

  test('蓝牙设备没有绑定时不选中其他设备的历史凭据', () async {
    final store = _Store()
      ..records = [
        WifiBinding(
            deviceId: _serviceId,
            tokenId: _appInstanceId,
            token: _appToken,
            pin: '',
            host: '',
            clientId: 'gateway',
            state: 'active'),
      ];
    final controller = _Controller(_Ble(), store, _Gateway());
    addTearDown(controller.dispose);
    await controller.load();
    await controller.syncSelectedWithDevice();
    expect(controller.selected, isNull);
    expect(store.records, hasLength(1));
  });

  test('蓝牙重连后丢弃旧会话的授权结果', () async {
    final store = _Store()
      ..records = [
        WifiBinding(
            deviceId: _deviceId,
            tokenId: _appInstanceId,
            token: _appToken,
            pin: '',
            host: '',
            clientId: 'gateway',
            state: 'active'),
      ];
    final gateway = _Gateway()..probes.add(200);
    final controller = _Controller(_Ble(), store, gateway);
    addTearDown(controller.dispose);
    await controller.load(selectFirst: false);
    expect(controller.selected, isNull);
    await controller.syncSelectedWithDevice(
        sessionChanged: () => gateway.probes.isEmpty);
    expect(gateway.probes, isEmpty);
    expect(controller.selected, isNull);
    expect(store.records, hasLength(1));
  });

  for (final codes in <List<int?>>[
    [401, null],
    [403, 401],
    [401, 200],
    [503, 403],
  ]) {
    test('首屏只读核对保留所有凭据 $codes', () async {
      final store = _Store()
        ..records = [
          for (final id in [_appInstanceId, _oldCredentialId])
            WifiBinding(
                deviceId: _deviceId,
                tokenId: id,
                token: _appToken,
                pin: '',
                host: '',
                clientId: 'gateway',
                state: 'active'),
        ];
      final gateway = _Gateway()..probes.addAll(codes);
      final controller = _Controller(_Ble(), store, gateway);
      addTearDown(controller.dispose);
      await controller.load();
      await controller.syncSelectedWithDevice();
      expect(store.records, hasLength(2));
      expect(controller.records, hasLength(2));
      expect(gateway.probes, isEmpty);
      expect(
          controller.selected?.tokenId,
          codes.last == 401
              ? null
              : codes.first == 401
                  ? _oldCredentialId
                  : _appInstanceId);
    });
  }

  test('网关授权失效时重置不会清除设备授权', () async {
    final ble = _Ble();
    final store = _Store()
      ..records = [
        WifiBinding(
          deviceId: _deviceId,
          tokenId: _appInstanceId,
          token: _appToken,
          pin: '',
          host: '',
          clientId: 'gateway',
          state: 'active',
        )
      ];
    final controller = _Controller(ble, store, _Gateway()..denyAppList = true);
    await controller.load();
    await controller.resetDeviceServiceAuthorization();
    expect(controller.error, isNotNull);
    expect(ble.requests.any((request) => request['op'] == 'wifi.service.clear'),
        isFalse);
    controller.dispose();
  });

  test('网关不支持回执或不可达时不清除设备授权', () async {
    final ble = _Ble();
    final store = _Store()
      ..records = [
        WifiBinding(
          deviceId: _deviceId,
          tokenId: _appInstanceId,
          token: _appToken,
          pin: '',
          host: '',
          clientId: 'gateway',
          state: 'active',
        )
      ];
    final controller = _Controller(ble, store, _Gateway()..receipt = null);
    await controller.load();
    await controller.resetDeviceServiceAuthorization();
    expect(controller.error, contains('无法确认'));
    expect(ble.requests.any((r) => r['op'] == 'wifi.service.clear'), isFalse);
    controller.dispose();
  });

  test('设备已清除而网关暂时不可用时保留凭据并可重试', () async {
    final ble = _Ble();
    final store = _Store()
      ..records = [
        WifiBinding(
          deviceId: _deviceId,
          tokenId: _appInstanceId,
          token: _appToken,
          pin: '',
          host: '',
          clientId: 'gateway',
          state: 'active',
        )
      ];
    final gateway = _Gateway()..failResetOnce = true;
    final controller = _Controller(ble, store, gateway);
    await controller.load();
    await controller.resetDeviceServiceAuthorization();
    expect(controller.error, contains('尚未确认'));
    expect(store.records, hasLength(1));
    await controller.resetDeviceServiceAuthorization();
    expect(controller.error, isNull);
    expect(gateway.resetCalls, 2);
    expect(store.records, isEmpty);
    controller.dispose();
  });

  test('重置回执丢失后查询到完成，清理本机记录且不重复清设备', () async {
    final ble = _Ble();
    final store = _Store()
      ..records = [
        WifiBinding(
          deviceId: _deviceId,
          tokenId: _appInstanceId,
          token: _appToken,
          pin: '',
          host: '',
          clientId: 'gateway',
          state: 'active',
        )
      ];
    final gateway = _Gateway()..failResetOnce = true;
    final controller = _Controller(ble, store, gateway);
    await controller.load();
    await controller.resetDeviceServiceAuthorization();
    controller.dispose();
    gateway.denyAppList = true;
    gateway.receipt = true;
    final resumed = _Controller(ble, store, gateway);
    await resumed.load();
    await resumed.resetDeviceServiceAuthorization();
    expect(resumed.error, isNull);
    expect(store.records, isEmpty);
    expect(gateway.resetCalls, 1);
    expect(ble.requests.where((r) => r['op'] == 'wifi.service.clear'),
        hasLength(1));
    resumed.dispose();
  });

  test('重试时设备已换服务授权，不清除新的授权', () async {
    final ble = _Ble()
      ..activated = true
      ..confirmed = true
      ..activeCredential = _oldCredentialId;
    final store = _Store()
      ..records = [
        WifiBinding(
          deviceId: _deviceId,
          tokenId: _appInstanceId,
          token: _appToken,
          pin: '',
          host: '',
          clientId: 'gateway',
          state: 'active',
        )
      ];
    final gateway = _Gateway()..failResetOnce = true;
    final controller = _Controller(ble, store, gateway);
    await controller.load();
    await controller.resetDeviceServiceAuthorization();
    ble.activeCredential = _credentialId;
    await controller.resetDeviceServiceAuthorization();
    expect(controller.error, contains('设备授权已变化'));
    expect(ble.requests.where((r) => r['op'] == 'wifi.service.clear'),
        hasLength(1));
    expect(gateway.resetCalls, 1);
    controller.dispose();
  });

  test('加载多个手机凭据时保留不同的设备和 App 实例', () async {
    final store = _Store()
      ..records = [
        WifiBinding(
          deviceId: _deviceId,
          tokenId: _appInstanceId,
          token: _appToken,
          pin: '',
          host: '',
          clientId: 'gateway',
          state: 'active',
        ),
        WifiBinding(
          deviceId: _deviceId,
          tokenId: 'fedcba9876543210fedcba9876543210',
          token: 'another-app-token',
          pin: '',
          host: '',
          clientId: 'gateway',
          state: 'active',
        ),
        WifiBinding(
          deviceId: '99999999999999999999999999999999',
          tokenId: _appInstanceId,
          token: 'another-device-token',
          pin: '',
          host: '',
          clientId: 'gateway',
          state: 'active',
        ),
      ];
    final controller = _Controller(_Ble(), store, _Gateway());

    await controller.load();

    expect(controller.error, isNull);
    expect(controller.records, hasLength(3));
    controller.dispose();
  });

  test('首次配置经网关建立服务授权并保存手机凭据', () async {
    final ble = _Ble();
    final store = _Store();
    final gateway = _Gateway();
    final controller = _Controller(ble, store, gateway);

    await controller.bind();

    expect(controller.error, isNull);
    expect(controller.selected?.state, 'active');
    expect(controller.status?['bindingState'], 'active');
    // 手机凭据来自网关，不是设备服务 token。
    expect(controller.selected?.tokenId, _appInstanceId);
    expect(controller.selected?.token, _appToken);
    // 设备生成的服务 token 只转交网关，App 不持久化。
    expect(gateway.savedToken, _serviceToken);
    expect(gateway.savedCredential, _credentialId);
    expect(gateway.completed, isTrue);
    expect(gateway.verifyCalls, greaterThanOrEqualTo(1));
    expect(ble.confirmed, isTrue);
    expect(
        ble.requests.map((request) => request['op']),
        containsAllInOrder([
          'wifi.status',
          'wifi.service.status',
          'wifi.service.begin',
          'wifi.service.activate',
          'wifi.service.confirm',
        ]));
    expect(store.records.single.deviceId, _deviceId);
    expect(store.records.single.tokenId, _appInstanceId);
    controller.dispose();
  });

  test('设备已激活而网关完成暂时失败时保留事务并可恢复', () async {
    final ble = _Ble();
    final store = _Store();
    final gateway = _Gateway()..failCompleteOnce = true;
    final controller = _Controller(ble, store, gateway);

    await controller.bind();

    expect(controller.error, contains('恢复'));
    expect(ble.confirmed, isTrue);
    expect(store.pending, contains(_deviceId));
    expect(gateway.completed, isFalse);
    final saved = Map<String, dynamic>.from(store.pending[_deviceId]!);
    expect(saved['serviceToken'], _serviceToken);
    expect(ble.requests.where((r) => r['op'] == 'wifi.service.begin'),
        hasLength(1));

    final retry = _Controller(ble, store, gateway);
    await retry.bind();

    expect(retry.error, isNull);
    expect(retry.selected?.token, _appToken);
    expect(gateway.completed, isTrue);
    expect(gateway.openCalls, 1);
    expect(ble.requests.where((r) => r['op'] == 'wifi.service.begin'),
        hasLength(1));
    expect(store.pending, isEmpty);
    retry.dispose();
    controller.dispose();
  });

  test('恢复已核验的激活候选时不重写 Gateway 暂存凭据', () async {
    final ble = _Ble()..activated = true;
    final store = _Store();
    store.pending[_deviceId] = {
      'deviceId': _deviceId,
      'setupId': _setupId,
      'sessionToken': _sessionToken,
      'appInstanceId': _appInstanceId,
      'transactionId': _setupId,
      'serviceId': _serviceId,
      'credentialId': _credentialId,
      'serviceToken': _serviceToken,
      'stage': 'verified',
    };
    final gateway = _Gateway();
    final controller = _Controller(ble, store, gateway);

    await controller.bind();

    expect(controller.error, isNull);
    expect(gateway.saveCalls, 0);
    expect(ble.confirmed, isTrue);
    expect(gateway.completed, isTrue);
    expect(store.pending, isEmpty);
    expect(ble.requests.where((r) => r['op'] == 'wifi.service.begin'), isEmpty);
    controller.dispose();
  });

  test('激活后 Gateway 暂存丢失时使用安全断点补交同一凭据', () async {
    final ble = _Ble()..activated = true;
    final store = _Store();
    store.pending[_deviceId] = {
      'deviceId': _deviceId,
      'setupId': _setupId,
      'sessionToken': _sessionToken,
      'appInstanceId': _appInstanceId,
      'transactionId': _setupId,
      'serviceId': _serviceId,
      'credentialId': _credentialId,
      'serviceToken': _serviceToken,
      'stage': 'device_activated',
    };
    final gateway = _Gateway()..missingStagedOnce = true;
    final controller = _Controller(ble, store, gateway);

    await controller.bind();

    expect(controller.error, isNull);
    expect(gateway.saveCalls, 1);
    expect(gateway.savedToken, _serviceToken);
    expect(ble.confirmed, isTrue);
    expect(gateway.completed, isTrue);
    expect(store.pending, isEmpty);
    controller.dispose();
  });

  test('设备已完成服务授权且本机有凭据时直接复用，不重复配置', () async {
    final ble = _Ble()..activated = true;
    final store = _Store()
      ..records = [
        WifiBinding(
          deviceId: _deviceId,
          tokenId: _appInstanceId,
          token: _appToken,
          pin: '',
          host: '',
          clientId: 'gateway',
          state: 'active',
        )
      ];
    final gateway = _Gateway();
    final controller = _Controller(ble, store, gateway);

    await controller.bind();

    expect(controller.error, isNull);
    expect(controller.selected?.tokenId, _appInstanceId);
    expect(gateway.completed, isFalse);
    expect(gateway.verifyCalls, 0);
    expect(ble.requests.map((request) => request['op']),
        isNot(contains('wifi.service.begin')));
    controller.dispose();
  });

  test('设备已有服务授权但本机没有凭据时给出明确错误', () async {
    final ble = _Ble()..activated = true;
    final store = _Store();
    final gateway = _Gateway();
    final controller = _Controller(ble, store, gateway);

    await controller.bind();

    expect(controller.error, contains('本机没有访问凭据'));
    expect(gateway.completed, isFalse);
    controller.dispose();
  });

  test('SETUP_SESSION_INVALID 时按蓝牙状态核验：已确认授权不静默清除，未确认候选仅取消候选', () async {
    // 1) 设备已激活并确认新授权：绝不静默 clear/cancel，保留断点并明确提示
    final activeBle = _Ble()
      ..activated = true
      ..confirmed = true
      ..activeCredential = _credentialId;
    final store = _Store();
    store.pending[_deviceId] = {
      'deviceId': _deviceId,
      'setupId': _setupId,
      'sessionToken': _sessionToken,
      'appInstanceId': _appInstanceId,
      'transactionId': _setupId,
      'serviceId': _serviceId,
      'credentialId': _credentialId,
      'serviceToken': _serviceToken,
      'stage': 'device_confirmed',
    };
    final gateway = _Gateway()..failResumeInvalid = true;
    final activeCtrl = _Controller(activeBle, store, gateway);
    await activeCtrl.bind();
    expect(activeCtrl.error, contains('已存在有效服务授权'));
    expect(activeBle.requests.map((r) => r['op']),
        isNot(contains('wifi.service.clear')));
    expect(activeBle.requests.map((r) => r['op']),
        isNot(contains('wifi.service.cancel')));
    expect(store.pending, contains(_deviceId));
    activeCtrl.dispose();

    // 2) 设备仅保留未确认候选：仅调用 wifi.service.cancel 并清理失效断点
    final candBle = _Ble()..activated = true;
    final candStore = _Store();
    candStore.pending[_deviceId] = {
      'deviceId': _deviceId,
      'setupId': _setupId,
      'sessionToken': _sessionToken,
      'appInstanceId': _appInstanceId,
      'transactionId': _setupId,
      'serviceId': _serviceId,
      'credentialId': _credentialId,
      'serviceToken': _serviceToken,
      'stage': 'device_activated',
    };
    final candCtrl = _Controller(candBle, candStore, gateway);
    await candCtrl.bind();
    expect(candCtrl.error, contains('取消未确认候选'));
    expect(
        candBle.requests.map((r) => r['op']), contains('wifi.service.cancel'));
    expect(candBle.requests.map((r) => r['op']),
        isNot(contains('wifi.service.clear')));
    expect(candStore.pending, isEmpty);
    candCtrl.dispose();

    // 3) 设备存在另一个有效 active 授权且无候选事务：不能盲目清掉恢复断点
    final otherActiveBle = _Ble()
      ..activated = true
      ..confirmed = true
      ..activeCredential = _oldCredentialId;
    final otherStore = _Store();
    otherStore.pending[_deviceId] = {
      'deviceId': _deviceId,
      'setupId': _setupId,
      'sessionToken': _sessionToken,
      'appInstanceId': _appInstanceId,
      'transactionId': _setupId,
      'serviceId': _serviceId,
      'credentialId': _credentialId,
      'serviceToken': _serviceToken,
      'stage': 'session',
    };
    final otherCtrl = _Controller(otherActiveBle, otherStore, gateway);
    await otherCtrl.bind();
    expect(otherCtrl.error, contains('已存在有效服务授权'));
    expect(otherStore.pending, contains(_deviceId));
    expect(otherActiveBle.requests.map((r) => r['op']),
        isNot(contains('wifi.service.clear')));
    otherCtrl.dispose();
  });
}
