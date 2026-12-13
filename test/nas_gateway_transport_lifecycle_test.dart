import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mimivent_app/features/local_network/nas_gateway_models.dart';
import 'package:mimivent_app/features/local_network/nas_gateway_transport.dart';
import 'package:mimivent_app/features/local_network/wifi_binding.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final code in [
    'AUTH_REQUIRED',
    'INVALID_BEARER',
    'PERMISSION_DENIED',
    'GATEWAY_CONFIG_CHANGED',
    'GATEWAY_NOT_CONFIGURED'
  ]) {
    test('手机授权检查：$code 不再请求设备状态', () async {
      final gateway = _AccessGateway(code);
      addTearDown(gateway.dispose);
      final access =
          await gateway.checkAccess(_binding(), isCurrent: () => true);
      expect(
          access,
          code.startsWith('GATEWAY_')
              ? GatewayAccess.unavailable
              : GatewayAccess.rejected);
      expect(gateway.reads, 0);
    });
  }

  test('切换设备后不为旧设备补发状态请求', () async {
    var current = true;
    final gateway = _AccessGateway('INVALID_RESPONSE')
      ..onList = () {
        current = false;
      };
    addTearDown(gateway.dispose);
    expect(await gateway.checkAccess(_binding(), isCurrent: () => current),
        GatewayAccess.unavailable);
    expect(gateway.reads, 0);
  });

  test('旧版网关仅用同设备、同手机且有效的授权回包兜底', () async {
    final gateway = _AccessGateway('APP_LIST_UNAVAILABLE');
    addTearDown(gateway.dispose);
    for (final field in ['deviceId', 'appInstanceId', 'bindingState', 'none']) {
      gateway.invalidField = field;
      expect(await gateway.checkAccess(_binding(), isCurrent: () => true),
          field == 'none' ? GatewayAccess.verified : GatewayAccess.unavailable);
    }
    expect(gateway.reads, 4);
  });

  for (final scenario in [
    'expired',
    'device',
    'phone',
    'token',
    'changed',
    'ok'
  ]) {
    test('邀请兑换 $scenario 在临时网关完成，不提前覆盖已保存配置', () async {
      SharedPreferences.setMockInitialValues({});
      final response = Completer<HttpClientResponse>();
      final client = _FakeHttpClient(response);
      final transport = NasGatewayTransport(httpClientFactory: () => client);
      addTearDown(transport.dispose);
      await transport.saveConfig(
          url: 'https://old.example.test',
          certificatePin: 'a' * 64,
          enabled: true);
      final old = await transport.loadConfig();
      final pending = transport.redeemInvite(
          inviteCode: 'x' * 43,
          appInstanceId: 'b' * 32,
          name: '家庭手机',
          deviceId: 'c' * 32,
          url: 'https://new.example.test',
          certificatePin: 'd' * 64);
      await client.requestStarted.future;
      expect(client.uri?.host, 'new.example.test');
      expect(client.uri?.path, '/api/v1/invites/redeem');
      expect(await transport.loadConfig(), old);
      if (scenario == 'changed') {
        await transport.saveConfig(
            url: 'https://other.example.test',
            certificatePin: 'f' * 64,
            enabled: true);
      }
      response.complete(_FakeHttpClientResponse(
          scenario == 'expired' ? 403 : 200,
          utf8.encode(jsonEncode(scenario == 'expired'
              ? {'error': 'INVITE_INVALID_OR_EXPIRED'}
              : {
                  'deviceId': scenario == 'device' ? 'd' * 32 : 'c' * 32,
                  'appInstanceId': scenario == 'phone' ? 'a' * 32 : 'b' * 32,
                  'appToken': scenario == 'token' ? 'short' : 'x' * 43,
                }))));
      if (scenario == 'ok') {
        expect((await pending).deviceId, 'c' * 32);
      } else {
        await expectLater(
            pending,
            throwsA(isA<NasGatewayException>().having(
                (e) => e.code,
                'code',
                switch (scenario) {
                  'expired' => 'INVITE_INVALID_OR_EXPIRED',
                  'changed' => 'GATEWAY_CONFIG_CHANGED',
                  _ => 'INVALID_RESPONSE',
                })));
      }
      if (scenario != 'changed') expect(await transport.loadConfig(), old);
    });
  }

  test('已授权手机列表通过 Gateway 查询并校验当前设备身份', () async {
    SharedPreferences.setMockInitialValues({
      'mimivent.nas_gateway.enabled.v1': true,
      'mimivent.nas_gateway.url.v1': 'https://192.168.2.65:8444',
      'mimivent.nas_gateway.cert_pin.v1': 'a' * 64,
    });
    final response = Completer<HttpClientResponse>();
    final client = _FakeHttpClient(response);
    final transport = NasGatewayTransport(httpClientFactory: () => client);
    final resultFuture = transport.listApps(_binding());
    await client.requestStarted.future;
    response.complete(_FakeHttpClientResponse(
        200,
        utf8.encode(jsonEncode({
          'deviceId': 'a' * 32,
          'currentAppInstanceId': 'b' * 32,
          'currentRole': 'control',
          'apps': [
            {
              'appInstanceId': 'b' * 32,
              'role': 'control',
              'name': '已加入手机',
              'revoked': false,
            },
          ],
        }))));

    final result = await resultFuture;
    expect(client.method, 'GET');
    expect(client.uri?.path, '/api/v1/devices/${'a' * 32}/apps');
    expect(client.request.fakeHeaders.values['X-App-Instance-Id'], 'b' * 32);
    expect(result['currentRole'], 'control');
    expect((result['apps'] as List).length, 1);
    transport.dispose();
  });

  test('已加入手机可撤销其他手机的 Gateway 凭据', () async {
    SharedPreferences.setMockInitialValues({
      'mimivent.nas_gateway.enabled.v1': true,
      'mimivent.nas_gateway.url.v1': 'https://192.168.2.65:8444',
      'mimivent.nas_gateway.cert_pin.v1': 'a' * 64,
    });
    final response = Completer<HttpClientResponse>();
    final client = _FakeHttpClient(response);
    final transport = NasGatewayTransport(httpClientFactory: () => client);
    final revokeFuture = transport.revokeApp(_binding(), 'c' * 32);
    await client.requestStarted.future;
    response.complete(_FakeHttpClientResponse(
        200,
        utf8.encode(jsonEncode({
          'deviceId': 'a' * 32,
          'appInstanceId': 'c' * 32,
          'revoked': true,
        }))));

    await revokeFuture;
    expect(client.method, 'DELETE');
    expect(client.uri?.path, '/api/v1/devices/${'a' * 32}/apps/${'c' * 32}');
    transport.dispose();
  });

  test('设备拒绝 NAS 服务 token 时给出授权不同步和恢复提示', () async {
    SharedPreferences.setMockInitialValues({
      'mimivent.nas_gateway.enabled.v1': true,
      'mimivent.nas_gateway.url.v1': 'https://192.168.2.65:8444',
      'mimivent.nas_gateway.cert_pin.v1': 'a' * 64,
    });
    final response = Completer<HttpClientResponse>();
    final client = _FakeHttpClient(response);
    final transport = NasGatewayTransport(httpClientFactory: () => client);
    final read =
        transport.readPath(_binding(), '/api/stats?mode=today&limit=4');
    await client.requestStarted.future;
    response.complete(_FakeHttpClientResponse(
      200,
      utf8.encode(jsonEncode({
        'schemaVersion': 1,
        'deviceId': 'a' * 32,
        'statusCode': 401,
        'body': {'error': 'BINDING_INVALID'},
      })),
    ));

    await expectLater(
      read,
      throwsA(isA<NasGatewayException>()
          .having((error) => error.code, 'code', 'SERVICE_CREDENTIAL_MISMATCH')
          .having((error) => error.message, 'message', contains('重新加入'))),
    );
    expect(client.method, 'POST');
    transport.dispose();
  });

  test('网关配置变化后关闭旧连接并丢弃迟到的旧配置响应', () async {
    SharedPreferences.setMockInitialValues({
      'mimivent.nas_gateway.enabled.v1': true,
      'mimivent.nas_gateway.url.v1': NasGatewayTransport.defaultUrl,
      'mimivent.nas_gateway.cert_pin.v1': 'a' * 64,
    });
    final response = Completer<HttpClientResponse>();
    final client = _FakeHttpClient(response);
    final transport = NasGatewayTransport(httpClientFactory: () => client);
    final configurationTransport = NasGatewayTransport();

    final read = transport.tryReadState(_binding());
    await client.requestStarted.future;
    await configurationTransport.saveConfig(
      url: 'https://192.168.2.66:8444',
      certificatePin: 'b' * 64,
      enabled: true,
    );
    response.complete(_FakeHttpClientResponse(200, utf8.encode('{}')));

    expect(await read, isNull);
    expect(client.forceClosed, isTrue);
    transport.dispose();
    configurationTransport.dispose();
  });

  test('网关配置变化中断已发送的控制时保留结果未知', () async {
    SharedPreferences.setMockInitialValues({
      'mimivent.nas_gateway.enabled.v1': true,
      'mimivent.nas_gateway.url.v1': NasGatewayTransport.defaultUrl,
      'mimivent.nas_gateway.cert_pin.v1': 'a' * 64,
    });
    final response = Completer<HttpClientResponse>();
    final client = _FakeHttpClient(response);
    final transport = NasGatewayTransport(httpClientFactory: () => client);
    final configurationTransport = NasGatewayTransport();

    final write = transport.tryWrite(
      _binding(),
      path: '/api/auto',
      body: 'profile=production',
      requestId: 'request-1',
    );
    await client.request.requestClosed.future;
    await configurationTransport.saveConfig(
      url: 'https://192.168.2.66:8444',
      certificatePin: 'b' * 64,
      enabled: true,
    );
    response.complete(_FakeHttpClientResponse(
      200,
      utf8.encode(jsonEncode({
        'requestId': 'request-1',
        'httpStatus': 200,
        'body': {'ok': true},
      })),
    ));

    final result = await write;
    expect(result?.body['resultUnknown'], isTrue);
    expect(result?.body['commandPublished'], isNull);
    expect(client.forceClosed, isTrue);
    transport.dispose();
    configurationTransport.dispose();
  });

  test('REQUEST_ID_CONFLICT 即使携带 commandPublished:false 也必须保留未知并保护原 requestId',
      () async {
    SharedPreferences.setMockInitialValues({
      'mimivent.nas_gateway.enabled.v1': true,
      'mimivent.nas_gateway.url.v1': 'https://192.168.2.65:8444',
      'mimivent.nas_gateway.cert_pin.v1': 'a' * 64,
    });
    final conflictResp = Completer<HttpClientResponse>();
    final transport = NasGatewayTransport(
        httpClientFactory: () => _FakeHttpClient(conflictResp));
    final future = transport.tryWrite(
      _binding(),
      path: '/api/timed',
      body: 'mode=off',
      requestId: 'req-conflict',
    );
    conflictResp.complete(_FakeHttpClientResponse(
      409,
      utf8.encode(jsonEncode({
        'error': 'REQUEST_ID_CONFLICT',
        'commandPublished': false,
      })),
    ));
    final result = await future;
    expect(result?.statusCode, 409);
    expect(result?.body['resultUnknown'], isTrue);
    expect(result?.commandOutcomeKnown, isFalse);
    transport.dispose();
  });

  test('DEVICE_STATE_UNCONFIRMED 且 commandPublished:false 时确认未发送', () async {
    SharedPreferences.setMockInitialValues({
      'mimivent.nas_gateway.enabled.v1': true,
      'mimivent.nas_gateway.url.v1': 'https://192.168.2.65:8444',
      'mimivent.nas_gateway.cert_pin.v1': 'a' * 64,
    });
    final resp = Completer<HttpClientResponse>();
    final transport =
        NasGatewayTransport(httpClientFactory: () => _FakeHttpClient(resp));
    final future = transport.tryWrite(
      _binding(),
      path: '/api/timed',
      body: 'mode=on',
      requestId: 'req-unconfirmed',
    );
    resp.complete(_FakeHttpClientResponse(
      503,
      utf8.encode(jsonEncode({
        'error': 'DEVICE_STATE_UNCONFIRMED',
        'commandPublished': false,
      })),
    ));
    final result = await future;
    expect(result?.statusCode, 503);
    expect(result?.body['resultUnknown'], isFalse);
    expect(result?.commandOutcomeKnown, isTrue);
    transport.dispose();
  });
}

WifiBinding _binding() => WifiBinding(
      deviceId: 'a' * 32,
      tokenId: 'b' * 32,
      token: 'c' * 43,
      pin: 'd' * 64,
      host: '192.168.2.5',
      clientId: 'test-client',
      state: 'active',
    );

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(Completer<HttpClientResponse> response)
      : request = _FakeHttpClientRequest(response);

  final _FakeHttpClientRequest request;
  final requestStarted = Completer<void>();
  bool forceClosed = false;
  String? method;
  Uri? uri;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    method = 'GET';
    uri = url;
    if (!requestStarted.isCompleted) requestStarted.complete();
    return request;
  }

  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    method = 'POST';
    uri = url;
    if (!requestStarted.isCompleted) requestStarted.complete();
    return request;
  }

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) async {
    method = 'DELETE';
    uri = url;
    if (!requestStarted.isCompleted) requestStarted.complete();
    return request;
  }

  @override
  void close({bool force = false}) {
    forceClosed = force;
  }

  @override
  set connectionTimeout(Duration? value) {}

  @override
  set badCertificateCallback(BadCertificateCallback? callback) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  _FakeHttpClientRequest(this._response);

  final Completer<HttpClientResponse> _response;
  final requestClosed = Completer<void>();

  final _FakeHttpHeaders _headers = _FakeHttpHeaders();
  _FakeHttpHeaders get fakeHeaders => _headers;

  @override
  HttpHeaders get headers => _headers;

  @override
  Future<HttpClientResponse> close() {
    if (!requestClosed.isCompleted) requestClosed.complete();
    return _response.future;
  }

  @override
  void write(Object? object) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  ContentType? contentType;
  final Map<String, Object> values = {};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeHttpClientResponse(this.statusCode, List<int> bytes)
      : _stream = Stream<List<int>>.value(bytes);

  final Stream<List<int>> _stream;

  @override
  final int statusCode;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      _stream.listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AccessGateway extends NasGatewayTransport {
  _AccessGateway(this.code);
  final String code;
  int reads = 0;
  void Function()? onList;
  String invalidField = 'none';
  @override
  Future<Map<String, dynamic>> listApps(WifiBinding binding) async {
    onList?.call();
    throw NasGatewayException(code, '无法获取列表');
  }

  @override
  Future<NasGatewayHttpResult?> tryReadState(WifiBinding binding) async {
    reads++;
    return NasGatewayHttpResult(200, {
      'deviceId': binding.deviceId,
      'appInstanceId': binding.tokenId,
      'bindingState': 'active',
      'stale': true,
      if (invalidField != 'none') invalidField: 'mismatch',
    });
  }
}
