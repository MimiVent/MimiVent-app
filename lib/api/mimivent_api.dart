import 'package:flutter/foundation.dart';

import '../app/app_identity.dart';
import '../core/diagnostics/app_diagnostics_log.dart';
import '../data/models.dart';
import '../transport/device_transport.dart';

/// 把应用内操作映射到固件已有的 /api/* 控制接口。
class MimiVentApi {
  MimiVentApi(this._transport, {this.diagnostics});

  final DeviceTransport _transport;
  final AppDiagnosticsLog? diagnostics;
  String? _lastLoggedFirmware;
  final Map<String, DateTime> _lastReadFailureAt = {};
  String? _lastStatusSignature;
  DateTime? _lastStatusSummaryAt;

  /// 设备在忙（例如正在做网络收发）时会静默丢弃请求，表现为 6 秒无回包。
  /// 读取是幂等的，超时后重试一次通常就能拿到结果；写请求一律不重试，
  /// 避免重复执行设备命令。
  Future<Map<String, dynamic>> _request({
    required String method,
    required String path,
    required TimingProfile profile,
    Map<String, String> query = const {},
    String body = '',
  }) async {
    try {
      return await _requestOnce(
          method: method, path: path, profile: profile, query: query, body: body);
    } catch (error) {
      final text = error.toString();
      // 设备明确回“忙”说明这次请求没有被接受，写请求也可以安全重试一次；
      // 而读取超时只是没等到回包，同样值得再试一次。
      final retryable = text.contains('设备忙') ||
          (method == 'GET' && text.contains('蓝牙请求超时'));
      if (!retryable) rethrow;
      diagnostics?.info('设备接口', '$method $path 暂不可用，短暂等待后重试一次');
      await Future<void>.delayed(Duration(milliseconds: method == 'GET' ? 250 : 120));
      return _requestOnce(
          method: method, path: path, profile: profile, query: query, body: body);
    }
  }

  Future<Map<String, dynamic>> _requestOnce({
    required String method,
    required String path,
    required TimingProfile profile,
    Map<String, String> query = const {},
    String body = '',
  }) async {
    try {
      final response = await _transport.send(DeviceRequest(
        method: method,
        path: path,
        query: {'profile': profile.wireValue, ...query},
        body: body,
      ));
      final json = decodeJsonObject(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final raw = json['error']?.toString() ?? 'HTTP ${response.statusCode}';
        final message = _friendlyError(raw);
        if (response.statusCode == 423) {
          throw DeviceBusyException(message.isEmpty ? '设备正在执行 OTA' : message);
        }
        if (method == 'GET') {
          _logReadFailure(path, message);
        } else {
          diagnostics?.warning('设备接口', '$method $path 失败：$message');
        }
        throw DeviceApiException(message);
      }
      _lastReadFailureAt.remove(path);
      if (method != 'GET') {
        diagnostics?.info('设备接口', '$method $path 执行成功');
      }
      return json;
    } on DeviceApiException {
      rethrow;
    } catch (error) {
      if (method == 'GET') {
        _logReadFailure(path, error);
      } else {
        diagnostics?.error('设备接口', '$method $path 通信失败：$error');
      }
      rethrow;
    }
  }

  /// 状态每秒轮询；相同读取错误最多每 30 秒记一次，避免日志被重复错误刷满。
  void _logReadFailure(String path, Object error) {
    final now = DateTime.now();
    final previous = _lastReadFailureAt[path];
    if (previous != null &&
        now.difference(previous) < const Duration(seconds: 30)) {
      return;
    }
    _lastReadFailureAt[path] = now;
    diagnostics?.error('设备读取', 'GET $path 失败：$error');
  }

  String _friendlyError(String raw) {
    switch (raw) {
      case 'APP_UPDATE_REQUIRED':
        return '此设备已升级 BLE 控制协议，请更新 MimiVent App 后重新连接。';
      case 'PROFILE_MISMATCH':
        return '设备环境已变化，请先同步或切换环境';
      case 'PIR_HIGH':
        return '检测到活动，已阻止临时排风';
      case 'busy':
        return '设备忙，请稍后重试';
      case 'STARTUP_COOLDOWN':
        return '设备仍在开机冷静期';
      default:
        return raw;
    }
  }

  Future<DeviceStatus> getStatus(TimingProfile profile) async {
    final json = await _request(
      method: 'GET',
      path: '/api/status',
      profile: profile,
    );
    late final DeviceStatus status;
    try {
      status = DeviceStatus.fromJson(json);
      if (status.viewProfile != profile) {
        throw FormatException(
          '设备状态环境不匹配：请求 ${profile.wireValue}，'
          '收到 ${status.viewProfile.wireValue}',
        );
      }
    } catch (error) {
      diagnostics?.error('设备状态', '响应数据校验失败：$error');
      rethrow;
    }
    final firmware = status.firmware;
    if (firmware != _lastLoggedFirmware) {
      if (kDebugMode) {
        debugPrint(
            '[${AppIdentity.productName}][BLE] /api/status returned firmware=$firmware');
      }
      diagnostics?.info('设备信息', '已读取固件版本 v$firmware');
      _lastLoggedFirmware = firmware;
    }
    _logStatusSummary(status);
    return status;
  }

  /// 手机时间只负责校准设备日历，不影响风机状态机的 millis() 计时。
  Future<void> syncClock(TimingProfile profile) async {
    final now = DateTime.now();
    final epochSeconds = now.millisecondsSinceEpoch ~/ 1000;
    final utcOffsetMinutes = now.timeZoneOffset.inMinutes;
    await _request(
      method: 'POST',
      path: '/api/time',
      profile: profile,
      body: 'unixTime=$epochSeconds&utcOffsetMinutes=$utcOffsetMinutes',
    );
    diagnostics?.info('设备时间', '已用手机时间校准设备时钟和本地时区');
  }

  Future<Map<String, dynamic>> getStatistics(
    TimingProfile profile,
    String range, {
    int offset = 0,
  }) async {
    return _request(
      method: 'GET',
      path: '/api/stats',
      profile: profile,
      query: {'mode': range, 'offset': '$offset'},
      // BLE 协议将附加查询参数放在表单体中；HTTP 页面仍走标准 URL query。
      body: 'offset=$offset',
    );
  }

  /// 统一范围统计：from/to 是 UTC 秒，tzOffsetSeconds 必须是设备固定偏移。
  /// 粒度由固件按规则选择，客户端不传 bucketHours。
  Future<Map<String, dynamic>> getStatisticsRange(
    TimingProfile profile, {
    required int from,
    required int to,
    required int tzOffsetSeconds,
  }) async {
    final parameters = {
      'from': '$from',
      'to': '$to',
      'tzOffsetSeconds': '$tzOffsetSeconds',
    };
    return _request(
      method: 'GET',
      path: '/api/stats/range',
      profile: profile,
      query: parameters,
      body: parameters.entries
          .map((entry) => '${entry.key}=${entry.value}')
          .join('&'),
    );
  }

  /// 按任意时间段、事件类型和页码读取原始事件，不在固件侧合并事件。
  Future<DeviceEventPage> queryEvents(
    TimingProfile profile,
    DeviceEventQuery query,
  ) async {
    final parameters = query.toQueryParameters();
    final response = await _request(
      method: 'GET',
      path: '/api/events',
      profile: profile,
      query: parameters,
      // BLE 协议通过请求体传递查询条件；HTTP 控制台对应 URL query 参数。
      body: parameters.entries
          .map((entry) => '${entry.key}=${entry.value}')
          .join('&'),
    );
    try {
      return DeviceEventPage.fromJson(
        response,
        requestedStart: query.start.millisecondsSinceEpoch ~/ 1000,
        requestedEnd: query.end.millisecondsSinceEpoch ~/ 1000,
      );
    } catch (error) {
      diagnostics?.error('设备事件', '响应数据校验失败：$error');
      rethrow;
    }
  }

  Future<TimingSettings> getSettings(TimingProfile profile) async {
    final json = await _request(
      method: 'GET',
      path: '/api/settings',
      profile: profile,
    );
    try {
      final responseProfile = json['profile'];
      if (responseProfile != profile.wireValue) {
        throw FormatException(
          '设备配置环境不匹配：期望 ${profile.wireValue}，收到 $responseProfile',
        );
      }
      return TimingSettings.fromJson(json);
    } catch (error) {
      diagnostics?.error('设备配置', '响应数据校验失败：$error');
      rethrow;
    }
  }

  /// 状态轮询忽略倒计时等每秒变化字段，只在状态变化或每 30 秒记摘要。
  void _logStatusSummary(DeviceStatus status) {
    final signature = [
      status.fan,
      status.pir,
      status.mode,
      status.phase,
      status.activeProfile.wireValue,
      status.viewProfile.wireValue,
    ].join('|');
    final changed = signature != _lastStatusSignature;
    final now = DateTime.now();
    final summaryDue = _lastStatusSummaryAt == null ||
        now.difference(_lastStatusSummaryAt!) >= const Duration(seconds: 30);
    if (!changed && !summaryDue) return;

    final reason = changed ? '状态变化' : '定期摘要';
    diagnostics?.info(
      '设备状态',
      '$reason：风机=${status.fan ? '运行' : '停止'}，'
          'PIR=${status.pir ? 'HIGH' : 'LOW'}，模式=${status.mode}，'
          '阶段=${status.phase}，设备环境=${status.activeProfile.label}，'
          '查看环境=${status.viewProfile.label}',
    );
    _lastStatusSignature = signature;
    _lastStatusSummaryAt = now;
  }

  Future<void> saveSettings(
      TimingProfile profile, TimingSettings settings) async {
    await _request(
      method: 'POST',
      path: '/api/settings',
      profile: profile,
      body: settings.toFormBody(),
    );
  }

  Future<void> resetSettings(TimingProfile profile) async {
    await _request(
        method: 'POST', path: '/api/settings/reset', profile: profile);
  }

  Future<void> setAuto(TimingProfile profile,
      {bool replace = false, bool switchProfile = false}) async {
    await _request(
      method: 'POST',
      path: '/api/auto',
      profile: profile,
      query: {
        if (replace) 'replace': '1',
        if (switchProfile) 'switch': '1',
      },
    );
  }

  Future<void> startTimed(TimingProfile profile, {bool replace = false}) async {
    await _request(
        method: 'POST',
        path: '/api/timed',
        profile: profile,
        query: {
          'mode': 'on',
          if (replace) 'replace': '1',
        });
  }

  Future<void> startPause(TimingProfile profile, {bool replace = false}) async {
    await _request(
        method: 'POST',
        path: '/api/timed',
        profile: profile,
        query: {
          'mode': 'off',
          if (replace) 'replace': '1',
        });
  }

  Future<void> startFanTest(TimingProfile profile,
      {bool replace = false}) async {
    await _request(
      method: 'POST',
      path: '/api/test-fan',
      profile: profile,
      query: {if (replace) 'replace': '1'},
    );
  }

  Future<void> armLockOff(TimingProfile profile) async {
    await _request(
        method: 'POST',
        path: '/api/lockoff',
        profile: profile,
        query: {'stage': 'prepare'});
  }

  Future<void> confirmLockOff(TimingProfile profile,
      {bool replace = false}) async {
    await _request(
      method: 'POST',
      path: '/api/lockoff',
      profile: profile,
      query: {'stage': 'confirm', if (replace) 'replace': '1'},
    );
  }

  Future<void> cancelLockOff(TimingProfile profile) async {
    await _request(
        method: 'POST',
        path: '/api/lockoff',
        profile: profile,
        query: {'stage': 'cancel'});
  }
}

class DeviceApiException implements Exception {
  const DeviceApiException(this.message);
  final String message;
  @override
  String toString() => message;
}
