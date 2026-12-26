/// 手机授权与设备在线状态分开判断，网络异常不能视作撤销授权。
enum GatewayAccess { verified, rejected, unavailable }

class NasGatewayException implements Exception {
  const NasGatewayException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

class NasGatewayHttpResult {
  const NasGatewayHttpResult(this.statusCode, this.body,
      {this.commandOutcomeKnown = false});

  final int statusCode;
  final Map<String, dynamic> body;

  /// true 表示已确定命令没有发布，或设备已经返回最终 ACK。
  /// false 表示命令可能已执行但结果未知，必须保留 pending。
  final bool commandOutcomeKnown;

  static const _deviceErrors = {
    'DEVICE_OFFLINE': '设备当前离线，请检查设备电源与网络',
    'DEVICE_STATE_UNCONFIRMED': '尚未收到设备实时状态，请等待设备上报或使用蓝牙控制',
    'DEVICE_ACK_TIMEOUT': '设备未响应准备请求，请检查设备网络或使用蓝牙控制',
  };

  // 旧网关外层 HTTP 200、内层 409 也可能只说明原请求仍待确认。
  static const _unknownRequestErrors = {
    'REQUEST_UNKNOWN',
    'REQUEST_IN_PROGRESS',
    'REQUEST_BODY_UNKNOWN',
    'REQUEST_ID_CONFLICT',
    'GATEWAY_RESULT_UNKNOWN',
  };

  bool get controlResultUnknown =>
      body['resultUnknown'] == true ||
      _unknownRequestErrors.contains(body['error']) ||
      (_deviceErrors.containsKey(body['error']) &&
          body['commandPublished'] != false);

  String? get deviceUnavailableMessage {
    final fallback = _deviceErrors[body['error']];
    if (fallback == null || controlResultUnknown) return null;
    final message = body['message'];
    final reason = message is String && message.trim().isNotEmpty
        ? message.trim()
        : fallback;
    return '本次控制未执行，网关暂不可控。$reason';
  }
}

String timeSyncSourceLabel(Object? source) => switch (source) {
      'phone' => '手机蓝牙',
      'nas' => 'NAS MQTT',
      'none' => '未同步',
      _ => '未知',
    };

/// 校验网关响应的路由设备身份。body.deviceId 可是统计数据集 ID，语义不同。
void validateGatewayReadDeviceId(
    Map<String, dynamic> envelope, String expectedDeviceId) {
  if (envelope['deviceId'] != expectedDeviceId) {
    throw const NasGatewayException('DEVICE_MISMATCH', '网关查询返回了其他设备的数据');
  }
}
