import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mimivent_app/features/statistics/presentation/statistics_page.dart';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mimivent_app/data/device_connection_manager.dart';
import 'package:mimivent_app/data/device_repository.dart';
import 'package:mimivent_app/data/mimivent_controller.dart';
import 'package:mimivent_app/data/models.dart';
import 'package:mimivent_app/data/statistics_query.dart';
import 'package:mimivent_app/ble/mimivent_ble_manager.dart';
import 'package:mimivent_app/ble/ble_request_queue.dart';
import 'package:mimivent_app/features/control/control_operation.dart';
import 'package:mimivent_app/features/connection/connection_status_badge.dart';
import 'package:mimivent_app/features/local_network/nas_gateway_transport.dart';
import 'package:mimivent_app/features/local_network/nas_pending_request_store.dart';
import 'package:mimivent_app/features/local_network/wifi_binding.dart';
import 'package:mimivent_app/features/local_network/nas_gateway_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('离线查看时成功连接 MQTT 后退出离线模式', () async {
    final controller = MimiVentController(
      bleManager: _FakeBleManager(),
      deviceRepository: _FakeRepository(),
      nasGatewayTransport: _FakeNasGateway(),
    );
    addTearDown(controller.dispose);
    await controller.enterOfflineViewing();
    expect(controller.offlineViewing, isTrue);
    await controller.activateNasMqtt(_binding());
    expect(controller.offlineViewing, isFalse);
    expect(controller.nasMqttActive, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(
        (await SharedPreferences.getInstance())
            .getBool('mimivent.offline_viewing'),
        isFalse);
  });

  test('NAS 环境切换同时更新设置和状态，旧缓存不回退环境', () async {
    final gateway = _FakeNasGateway();
    gateway.onReadPath = (_) async => {
          ...gateway.state,
          'activeProfile': 'dev',
          'viewProfile': 'dev',
          'startupCooldownMs': 5000,
          'leaveConfirmMs': 0,
          'autoExhaustMs': 10000,
          'manualExhaustMs': 10000,
          'pauseMs': 10000
        };
    final controller = MimiVentController(
        bleManager: _FakeBleManager(),
        deviceRepository: _FakeRepository(),
        nasGatewayTransport: gateway);
    addTearDown(controller.dispose);
    await controller.activateNasMqtt(_binding());
    final mismatches = <bool>[];
    controller.addListener(() => mismatches.add(controller.profileMatches));
    await controller.switchProfile(TimingProfile.dev);
    expect(controller.profile, TimingProfile.dev);
    expect(controller.settings?.pauseMs, 10000);
    expect(mismatches, everyElement(isTrue));
    await controller.refresh();
    expect(controller.profile, TimingProfile.dev);
    expect(controller.status?.activeProfile, TimingProfile.dev);
  });

  test('NAS 重置时间设置无需蓝牙，等待回执时显示正在执行', () async {
    final gateway = _FakeNasGateway();
    final response = Completer<NasGatewayHttpResult?>();
    gateway.onWrite = () => response.future;
    final controller = MimiVentController(
        bleManager: _FakeBleManager(),
        deviceRepository: _FakeRepository(),
        nasGatewayTransport: gateway);
    addTearDown(controller.dispose);
    await controller.activateNasMqtt(_binding());
    final resetting = controller.resetSettings();
    await Future<void>.delayed(Duration.zero);
    expect(controller.busy, isTrue);
    expect(controller.pendingNasMqttAction, '重置时间设置');
    expect(controller.nasMqttWriteInFlight, isTrue);
    response.complete(const NasGatewayHttpResult(200, {'ok': true}));
    await resetting;
    expect(controller.settings?.manualExhaustMs, 60000);
    expect(controller.pendingNasMqttAction, isNull);
    expect(controller.hasPendingNasMqttRequest, isFalse);
    expect(controller.busy, isFalse);
  });

  test('相同范围的并发调用等待同一次真实查询完成', () async {
    final gateway = _FakeNasGateway();
    gateway.state.addAll({'statsRangeApiVersion': 2, 'tzOffsetSeconds': 28800});
    final response = Completer<Map<String, dynamic>>();
    var calls = 0;
    gateway.onReadPath = (_) {
      calls++;
      return response.future;
    };
    final controller = MimiVentController(
        bleManager: _FakeBleManager(),
        deviceRepository: _FakeRepository(),
        nasGatewayTransport: gateway);
    addTearDown(controller.dispose);
    await controller.activateNasMqtt(_binding());
    final query =
        StatisticsQuery.today(now: 1794390000, tzOffsetSeconds: 28800);
    final first = controller.refreshStatisticsRange(query);
    var secondFinished = false;
    final second = controller
        .refreshStatisticsRange(query)
        .then((_) => secondFinished = true);
    await Future<void>.delayed(Duration.zero);
    expect(secondFinished, isFalse);
    expect(calls, 1);
    response.complete({'apiVersion': 2});
    await Future.wait([first, second]);
  });

  test('已切走的排队范围不会发给 NAS', () async {
    final gateway = _FakeNasGateway();
    gateway.state.addAll({'statsRangeApiVersion': 2, 'tzOffsetSeconds': 28800});
    final response = Completer<Map<String, dynamic>>();
    var calls = 0;
    gateway.onReadPath = (_) {
      calls++;
      return response.future;
    };
    final controller = MimiVentController(
        bleManager: _FakeBleManager(),
        deviceRepository: _FakeRepository(),
        nasGatewayTransport: gateway);
    addTearDown(controller.dispose);
    await controller.activateNasMqtt(_binding());
    final first = controller.refreshStatisticsRange(
        StatisticsQuery.today(now: 1794390000, tzOffsetSeconds: 28800));
    var visible = true;
    final obsolete = controller.refreshStatisticsRange(
        StatisticsQuery.yesterday(now: 1794390000, tzOffsetSeconds: 28800),
        shouldRead: () => visible);
    final cancelled = expectLater(obsolete, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    visible = false;
    response.complete({'apiVersion': 2});
    await first;
    await cancelled;
    expect(calls, 1);
  });

  test('设备明确拒绝限时任务切换时返回确认意图，不自动重发', () async {
    final gateway = _FakeNasGateway()
      ..writeResult = const NasGatewayHttpResult(
          409, {'error': '当前有限时任务，请先确认停止并切换'},
          commandOutcomeKnown: true);
    final controller = MimiVentController(
        bleManager: _FakeBleManager(),
        deviceRepository: _FakeRepository(),
        nasGatewayTransport: gateway);
    addTearDown(controller.dispose);
    await controller.activateNasMqtt(_binding());
    final result =
        await controller.executeOperation(ControlOperation.automatic);
    expect(result, isA<OperationNeedsReplacement>());
    expect(gateway.writeCalls, 1);
    expect(controller.hasPendingNasMqttRequest, isFalse);
  });

  test('NAS 统计查询等待期间控制无需等待查询完成', () async {
    final gateway = _FakeNasGateway();
    gateway.state.addAll({'statsRangeApiVersion': 2, 'tzOffsetSeconds': 28800});
    final response = Completer<Map<String, dynamic>>();
    gateway.onReadPath = (_) => response.future;
    final controller = MimiVentController(
        bleManager: _FakeBleManager(),
        deviceRepository: _FakeRepository(),
        nasGatewayTransport: gateway);
    addTearDown(controller.dispose);
    await controller.activateNasMqtt(_binding());
    final query =
        StatisticsQuery.today(now: 1794390000, tzOffsetSeconds: 28800);
    final reading = controller.refreshStatisticsRange(query);
    await Future<void>.delayed(Duration.zero);
    try {
      await controller.setAuto().timeout(const Duration(seconds: 1));
      expect(gateway.writeCalls, 1);
      expect(response.isCompleted, isFalse);
    } finally {
      response.complete({'apiVersion': 2});
      await reading;
    }
  });

  testWidgets('统计范围无缓存且网关失败时主体可重试', (tester) async {
    final gateway = _FakeNasGateway();
    gateway.state.addAll({'statsRangeApiVersion': 2, 'tzOffsetSeconds': 28800});
    var attempts = 0;
    gateway.onReadPath = (path) async {
      attempts++;
      throw const NasGatewayException('DEVICE_QUERY_TIMEOUT', '设备查询超时');
    };
    final controller = MimiVentController(
        bleManager: _FakeBleManager(),
        deviceRepository: _FakeRepository(),
        nasGatewayTransport: gateway);
    await controller.activateNasMqtt(_binding());
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatisticsPage(
                controller: controller, active: true, appVersion: '0.7.4'))));
    await tester.pumpAndSettle();
    expect(find.textContaining('暂时无法获取'), findsOneWidget);
    final before = attempts;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(attempts, greaterThan(before));
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('新版今日事件分页沿用范围游标，首批失败可重试并加载后续页', (tester) async {
    final gateway = _FakeNasGateway();
    gateway.state.addAll({'statsRangeApiVersion': 2, 'tzOffsetSeconds': 28800});
    var eventCalls = 0;
    final eventPaths = <Uri>[];
    gateway.onReadPath = (path) async {
      final uri = Uri.parse(path);
      if (uri.path == '/api/stats/range') {
        return {
          'apiVersion': 2,
          'from': int.parse(uri.queryParameters['from']!),
          'to': int.parse(uri.queryParameters['to']!),
          'dayCount': 1,
          'bucketHours': 1,
          'summary': <String, dynamic>{},
          'buckets': [],
          'coverage': <String, dynamic>{},
          'deviceId': 'dataset',
          'dataEpoch': 'epoch'
        };
      }
      eventPaths.add(uri);
      eventCalls++;
      if (eventCalls == 1) {
        throw const NasGatewayException('DEVICE_QUERY_TIMEOUT', '设备查询超时');
      }
      final more = uri.queryParameters['beforeId'] == null;
      return {
        'events': [
          for (final id in (more ? [10, 9] : [8]))
            {
              'id': id,
              'time': DateTime.now().millisecondsSinceEpoch ~/ 1000,
              'kind': 'activity',
              'state': 'completed',
              'durationSeconds': 1
            }
        ],
        'total': 3,
        'hasMore': more,
        'nextCursor': more ? 9 : null
      };
    };
    final controller = MimiVentController(
        bleManager: _FakeBleManager(),
        deviceRepository: _FakeRepository(),
        nasGatewayTransport: gateway);
    await controller.activateNasMqtt(_binding());
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatisticsPage(
                controller: controller, active: true, appVersion: '0.7.6'))));
    await tester.pumpAndSettle();
    final scrollable = find
        .descendant(
            of: find.byKey(const PageStorageKey('statistics-page')),
            matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(find.text('事件加载失败，点击重试'), 350,
        scrollable: scrollable);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('事件加载失败，点击重试'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('事件加载失败，点击重试'));
    await tester.pumpAndSettle();
    // 首批事件只存范围缓存，旧版 mode 缓存为空，仍应出现可用分页入口。
    expect(controller.statisticsFor('today'), isNull);
    await tester.drag(scrollable, const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(eventPaths.last.queryParameters['beforeId'], '9');
    expect(eventPaths.last.queryParameters['limit'], '8');
    expect(find.text('已显示全部可用事件'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('自定义日期支持只看这一天、上一步保留选择、取消保留原区间并固定显示已选范围', (tester) async {
    final gateway = _FakeNasGateway();
    gateway.state.addAll({'statsRangeApiVersion': 2, 'tzOffsetSeconds': 28800});
    gateway.onReadPath = (path) async {
      final uri = Uri.parse(path);
      if (uri.path == '/api/stats/range') {
        return {
          'apiVersion': 2,
          'from': int.parse(uri.queryParameters['from']!),
          'to': int.parse(uri.queryParameters['to']!),
          'dayCount': 1,
          'bucketHours': 1,
          'summary': <String, dynamic>{},
          'buckets': [],
          'coverage': <String, dynamic>{},
          'deviceId': 'dataset',
          'dataEpoch': 'epoch'
        };
      }
      return {'events': [], 'total': 0, 'hasMore': false};
    };
    final controller = MimiVentController(
        bleManager: _FakeBleManager(),
        deviceRepository: _FakeRepository(),
        nasGatewayTransport: gateway);
    await controller.activateNasMqtt(_binding());
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatisticsPage(
                controller: controller, active: true, appVersion: '0.7.4'))));
    await tester.pumpAndSettle();

    // 进入范围选择：第二步上一步返回第一步，取消不改变当前选中的“今天”。
    await tester.tap(find.text('更多时间'));
    await tester.pumpAndSettle();
    expect(find.text('选择开始日期'), findsOneWidget);
    expect(find.text('只看这一天'), findsOneWidget);
    await tester.tap(find.text('选结束日'));
    await tester.pumpAndSettle();
    expect(find.text('选择结束日期'), findsOneWidget);
    expect(find.textContaining('已选开始：'), findsOneWidget);
    await tester.tap(find.text('上一步'));
    await tester.pumpAndSettle();
    expect(find.text('选择开始日期'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.textContaining('当前查看：'), findsNothing);

    // 重新进入并直接点“只看这一天”，固定栏显示单日范围。
    await tester.tap(find.text('更多时间'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('只看这一天'));
    await tester.pumpAndSettle();
    expect(find.textContaining('（单日）'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('快速连续切换统计日期时跳过中间请求，设备恢复在线后自动重试失败范围', (tester) async {
    final gateway = _FakeNasGateway();
    gateway.state.addAll({'statsRangeApiVersion': 2, 'tzOffsetSeconds': 28800});
    final rangePaths = <String>[];
    var failRange = false;
    gateway.onReadPath = (path) async {
      final uri = Uri.parse(path);
      if (uri.path == '/api/stats/range') {
        rangePaths.add(path);
        if (failRange) {
          throw const NasGatewayException('DEVICE_OFFLINE', '设备已离线');
        }
        return {
          'apiVersion': 2,
          'from': int.parse(uri.queryParameters['from']!),
          'to': int.parse(uri.queryParameters['to']!),
          'dayCount': 7,
          'bucketHours': 12,
          'summary': <String, dynamic>{'runtimeSeconds': 120},
          'buckets': [],
          'coverage': <String, dynamic>{},
          'deviceId': 'dataset',
          'dataEpoch': 'epoch'
        };
      }
      return {'events': [], 'total': 0, 'hasMore': false};
    };
    final controller = MimiVentController(
        bleManager: _FakeBleManager(),
        deviceRepository: _FakeRepository(),
        nasGatewayTransport: gateway);
    await controller.activateNasMqtt(_binding());
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatisticsPage(
                controller: controller, active: true, appVersion: '0.7.6'))));
    await tester.pumpAndSettle();

    rangePaths.clear();
    // 在防抖窗口内连续切 昨天 → 前天 → 近 7 天，只发出最终的近 7 天查询。
    await tester.tap(find.text('昨天'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('前天'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('近 7 天'));
    await tester.pumpAndSettle();
    expect(rangePaths.length, 1);

    // 模拟设备短暂离线导致自选/切换失败，恢复在线后自动重新拉取。
    failRange = true;
    gateway.state['stale'] = true;
    gateway.state['stateFreshness'] = 'stale';
    await controller.loadSettings();
    await tester.tap(find.text('前天'));
    await tester.pumpAndSettle();
    expect(find.textContaining('恢复在线后将自动重试'), findsOneWidget);

    failRange = false;
    gateway.state['stale'] = false;
    gateway.state['stateFreshness'] = 'fresh';
    await controller.loadSettings();
    await tester.pumpAndSettle();
    expect(find.textContaining('暂时无法获取'), findsNothing);
    expect(rangePaths.length, greaterThanOrEqualTo(2));

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  test('范围缓存隔离设备，批次变化后丢弃旧查询的迟到响应', () async {
    final ble = _FakeBleManager()
      ..connectionStatus = BleConnectionStatus.connected;
    final repository = _FakeRepository();
    final controller =
        MimiVentController(bleManager: ble, deviceRepository: repository);
    controller.status = _status('0.7.0')
        .copyWith(statsRangeApiVersion: 2, tzOffsetSeconds: 28800);
    final query =
        StatisticsQuery.today(now: 1793287800, tzOffsetSeconds: 28800);
    final other =
        StatisticsQuery.yesterday(now: 1793287800, tzOffsetSeconds: 28800);
    repository.onRange = (_) async =>
        {'apiVersion': 2, 'deviceId': 'physical-device', 'dataEpoch': 'old'};
    await controller.refreshStatisticsRange(query);
    expect(controller.statisticsRangeFor(query)?['dataEpoch'], 'old');
    ble.deviceIdentity = 'device-b';
    expect(controller.statisticsRangeFor(query), isNull);
    // 同一硬件由另一个连接身份访问（例如 BLE/WiFi 切换）。
    await controller.refreshStatisticsRange(query);
    ble.deviceIdentity = 'device-a';
    expect(controller.statisticsRangeFor(query)?['dataEpoch'], 'old');
    final delayed = Completer<Map<String, dynamic>>();
    repository.onRange = (_) => delayed.future;
    final pending = controller.refreshStatisticsRange(other);
    // 范围读取先检查本地缓存，再启动 BLE 请求。
    await Future<void>.delayed(const Duration(milliseconds: 20));
    repository.onRange = (_) async =>
        {'apiVersion': 2, 'deviceId': 'physical-device', 'dataEpoch': 'new'};
    await controller.refreshStatisticsRange(query);
    delayed.complete(
        {'apiVersion': 2, 'deviceId': 'physical-device', 'dataEpoch': 'old'});
    await pending;
    expect(controller.statisticsRangeFor(query)?['dataEpoch'], 'new');
    expect(controller.statisticsRangeFor(other), isNull);
    ble.deviceIdentity = 'device-b';
    expect(controller.statisticsRangeFor(query), isNull);
    controller.dispose();
  });

  test('统计范围先恢复本地快照，再用当前设备结果刷新', () async {
    final query =
        StatisticsQuery.today(now: 1793287800, tzOffsetSeconds: 28800);
    final ble = _FakeBleManager()
      ..connectionStatus = BleConnectionStatus.connected;
    final firstRepository = _FakeRepository()
      ..onRange = (_) async => {
            'apiVersion': 2,
            'deviceId': 'dataset-1',
            'dataEpoch': 'epoch-1',
            'from': query.from,
            'to': query.to,
            'tzOffsetSeconds': query.tzOffsetSeconds,
            'buckets': [],
          };
    final first =
        MimiVentController(bleManager: ble, deviceRepository: firstRepository);
    first.status = _status('0.7.0')
        .copyWith(statsRangeApiVersion: 2, tzOffsetSeconds: 28800);
    await first.refreshStatisticsRange(query);
    await Future<void>.delayed(Duration.zero);
    first.dispose();

    final pending = Completer<Map<String, dynamic>>();
    final secondRepository = _FakeRepository()..onRange = (_) => pending.future;
    final secondBle = _FakeBleManager()
      ..connectionStatus = BleConnectionStatus.connected;
    final second = MimiVentController(
        bleManager: secondBle, deviceRepository: secondRepository);
    addTearDown(second.dispose);
    second.status = _status('0.7.0')
        .copyWith(statsRangeApiVersion: 2, tzOffsetSeconds: 28800);
    final refresh = second.refreshStatisticsRange(query);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(second.statisticsRangeFor(query)?['deviceId'], 'dataset-1');
    expect(second.statisticsRangeUpdatedAtFor(query), isNotNull);
    pending.complete({
      'apiVersion': 2,
      'deviceId': 'dataset-1',
      'dataEpoch': 'epoch-1',
      'from': query.from,
      'to': query.to,
      'tzOffsetSeconds': query.tzOffsetSeconds,
      'buckets': [],
    });
    await refresh;
  });

  test('Dashboard WiFi 状态只从 NAS 网关读取', () async {
    final gateway = _FakeNasGateway();
    final controller = MimiVentController(
      bleManager: _FakeBleManager(),
      deviceRepository: _FakeRepository(),
      nasGatewayTransport: gateway,
    );
    await controller.activateNasMqtt(_binding());
    expect(controller.status?.firmware, '0.7.1');
    expect(gateway.readCalls, 1);
    await controller.closeBluetoothSession();
    controller.deactivateNasMqtt();
    controller.dispose();
  });

  test('NAS MQTT 会话结束后迟到的状态不会覆盖新会话', () async {
    final gateway = _FakeNasGateway();
    final controller = MimiVentController(
      bleManager: _FakeBleManager(),
      deviceRepository: _FakeRepository(),
      nasGatewayTransport: gateway,
    );
    await controller.activateNasMqtt(_binding());

    final delayedRead = Completer<NasGatewayHttpResult?>();
    gateway.pendingRead = delayedRead;
    final refresh = controller.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(gateway.readCalls, 2);

    controller.deactivateNasMqtt();
    controller.status = _status('0.7.2');
    delayedRead.complete(NasGatewayHttpResult(200, {
      ..._gatewayState(),
      'firmware': '0.7.0',
    }));
    await refresh;

    expect(controller.status?.firmware, '0.7.2');
    controller.dispose();
  });

  test('Dashboard WiFi 设置复用 NAS MQTT 状态快照，不请求设备 HTTPS', () async {
    final gateway = _FakeNasGateway();
    final repository = _FakeRepository();
    final controller = MimiVentController(
      bleManager: _FakeBleManager(),
      deviceRepository: repository,
      nasGatewayTransport: gateway,
    );
    await controller.activateNasMqtt(_binding());
    final readsBefore = gateway.readCalls;

    await controller.loadSettings();

    expect(gateway.readCalls, readsBefore + 1);
    expect(controller.settings?.manualExhaustMs, 60000);
    expect(repository.settingsCalls, 0);
    controller.deactivateNasMqtt();
    controller.dispose();
  });

  test('Dashboard 对过期 NAS 快照显示缓存状态并保留样本年龄', () async {
    final gateway = _FakeNasGateway()
      ..state = {
        ..._gatewayState(),
        'stateFreshness': 'stale',
        'stale': true,
        'stateAgeMs': 18000,
      };
    final controller = MimiVentController(
      bleManager: _FakeBleManager(),
      deviceRepository: _FakeRepository(),
      nasGatewayTransport: gateway,
    );
    await expectLater(controller.activateNasMqtt(_binding()),
        throwsA(isA<NasGatewayException>()));
    expect(controller.nasStateStale, isTrue);
    expect(controller.nasStateAgeMs, 18000);
    controller.deactivateNasMqtt();
    controller.dispose();
  });

  test('Dashboard NAS MQTT 控制结果未知时保留 requestId 并阻止新命令', () async {
    final gateway = _FakeNasGateway()..writeUnknown = true;
    final controller = MimiVentController(
      bleManager: _FakeBleManager(),
      deviceRepository: _FakeRepository(),
      nasGatewayTransport: gateway,
    );
    await controller.activateNasMqtt(_binding());
    final first = await controller.executeOperation(ControlOperation.exhaust);
    final second = await controller.executeOperation(ControlOperation.pause);
    expect(first, isA<OperationRejected>());
    expect(second, isA<OperationRejected>());
    expect(gateway.writeCalls, 1);
    expect(gateway.queryCalls, 1);
    await controller.closeBluetoothSession();
    controller.deactivateNasMqtt();
    controller.dispose();
  });

  for (final code in [
    'DEVICE_OFFLINE',
    'DEVICE_STATE_UNCONFIRMED',
    'DEVICE_ACK_TIMEOUT',
  ]) {
    test('$code 未发布时提示未执行，旧 fresh 缓存不能恢复控制，新上报后允许新请求', () async {
      final gateway = _FakeNasGateway()
        ..state = {..._gatewayState(), 'stateAgeMs': 5000}
        ..writeResult = NasGatewayHttpResult(
            503,
            {
              'error': code,
              'commandPublished': false,
              if (code != 'DEVICE_ACK_TIMEOUT') 'message': '请检查设备网络',
            },
            commandOutcomeKnown: true);
      final controller = MimiVentController(
          bleManager: _FakeBleManager(),
          deviceRepository: _FakeRepository(),
          nasGatewayTransport: gateway);
      addTearDown(controller.dispose);
      await controller.activateNasMqtt(_binding());

      final result =
          await controller.executeOperation(ControlOperation.exhaust);
      expect((result as OperationRejected).reason, contains('未执行'));
      await Future<void>.delayed(Duration.zero);
      expect(controller.nasMqttActive, isTrue);
      expect(controller.nasStateStale, isTrue);
      expect(controller.lastError, contains('未执行'));
      expect(controller.hasPendingNasMqttRequest, isFalse);
      expect(controller.status?.fan, isFalse);
      await expectLater(controller.pause(), throwsStateError);
      expect(gateway.writeCalls, 1);

      gateway.state = {..._gatewayState(), 'stateAgeMs': 0};
      await controller.loadSettings();
      expect(controller.nasStateStale, isFalse);
      expect(controller.lastError, isNull);
      gateway.writeResult = null;
      await controller.exhaust();
      expect(gateway.writeCalls, 2);
      expect(gateway.queryCalls, 0);
    });
  }

  testWidgets('网关连接标识在状态不可用时不显示可控，恢复后重新显示，离线时显示离线查看', (tester) async {
    final connection = DeviceConnectionManager()..update(nasMqtt: true);
    addTearDown(connection.dispose);
    Widget badge(bool stale, {bool offline = false}) => MaterialApp(
        home: Scaffold(
            body: ConnectionStatusBadge(
                connection: connection,
                nasStateStale: stale,
                offline: offline)));
    await tester.pumpWidget(badge(true));
    expect(find.text('网关暂不可控'), findsOneWidget);
    expect(find.text('MQTT · 在线'), findsNothing);
    await tester.pumpWidget(badge(false));
    expect(find.text('网关暂不可控'), findsNothing);
    expect(find.text('MQTT · 在线'), findsOneWidget);
    await tester.pumpWidget(badge(false, offline: true));
    expect(find.text('离线查看'), findsOneWidget);
    expect(find.text('MQTT · 在线'), findsNothing);
  });

  for (final result in [
    const NasGatewayHttpResult(504, {
      'error': 'DEVICE_ACK_TIMEOUT',
      'commandPublished': true,
      'resultUnknown': true,
    }),
    for (final code in [
      'REQUEST_UNKNOWN',
      'REQUEST_IN_PROGRESS',
      'REQUEST_BODY_UNKNOWN',
      'REQUEST_ID_CONFLICT',
    ])
      NasGatewayHttpResult(409, {'error': code}, commandOutcomeKnown: true),
  ]) {
    test('${result.body['error']} 查询返回 UNKNOWN 时保留原请求，不能误报未执行或重发', () async {
      final gateway = _FakeNasGateway()
        ..queryResult = const NasGatewayHttpResult(404, {'error': 'UNKNOWN'})
        ..writeResult = result;
      final controller = MimiVentController(
          bleManager: _FakeBleManager(),
          deviceRepository: _FakeRepository(),
          nasGatewayTransport: gateway);
      addTearDown(controller.dispose);
      await controller.activateNasMqtt(_binding());
      final prefs = await SharedPreferences.getInstance();
      final operation =
          await controller.executeOperation(ControlOperation.exhaust);
      expect((operation as OperationRejected).reason, contains('结果未知'));
      expect(controller.nasStateStale, isFalse);
      final id = await NasPendingRequestStore.read(prefs, _binding());
      expect(id, isNotNull);
      await expectLater(controller.pause(), throwsStateError);
      expect(controller.hasPendingNasMqttRequest, isTrue);
      expect(await NasPendingRequestStore.read(prefs, _binding()), id);
      expect(gateway.queryCalls, 1);
      expect(gateway.writeCalls, 1);
    });
  }

  test('OTA 传输层重连后先校时再恢复配置，后续轮询不重复校时', () async {
    final ble = _FakeBleManager();
    final repository = _FakeRepository();
    final order = <String>[];
    repository.onSyncClock = (_) async {
      order.add('clock');
    };
    repository.onGetSettings = (_) async {
      order.add('settings');
      return _settings(300000);
    };
    final controller = MimiVentController(
      bleManager: ble,
      deviceRepository: repository,
    );
    // 模拟 OTA 管理器直接恢复 BLE，会绕过 controller.connect。
    ble.setConnected(true);
    await controller.refresh();
    expect(order, ['clock', 'settings']);
    await controller.refresh();
    expect(order, ['clock', 'settings']);
    await controller.closeBluetoothSession();
    controller.dispose();
  });

  test('重连校时期间断开后不再读取旧会话配置', () async {
    final ble = _FakeBleManager();
    final repository = _FakeRepository();
    repository.onSyncClock = (_) async {
      ble.setConnected(false);
    };
    final controller = MimiVentController(
      bleManager: ble,
      deviceRepository: repository,
    );
    ble.setConnected(true);
    await controller.refresh();
    expect(repository.settingsCalls, 0);
    expect(controller.settings, isNull);
    controller.dispose();
  });

  test('断开并快速重连时，旧会话不继续读配置或覆盖新状态', () async {
    final ble = _FakeBleManager();
    final repository = _FakeRepository();
    final oldStatus = Completer<DeviceStatus>();
    var statusCalls = 0;
    repository.onGetStatus = (_) {
      statusCalls++;
      if (statusCalls == 1) return Future.value(_status('old'));
      if (statusCalls == 2) return oldStatus.future;
      return Future.value(_status('new'));
    };
    final controller = MimiVentController(
      bleManager: ble,
      deviceRepository: repository,
    );
    final device = BluetoothDevice.fromId('device-id');

    await controller.connect(device);
    expect(repository.settingsCalls, 1);

    final oldRefresh = controller.refresh();
    await Future<void>.delayed(Duration.zero);
    ble.setConnected(false);
    await controller.connect(device);
    expect(controller.status?.firmware, 'new');
    expect(repository.settingsCalls, 2);

    oldStatus.complete(_status('old-response'));
    await oldRefresh;

    // 旧状态读取一旦发现会话变化，就不应再发起下一条配置读取。
    expect(repository.settingsCalls, 2);
    expect(controller.status?.firmware, 'new');
    expect(controller.lastError, isNull);

    await controller.closeBluetoothSession();
    controller.dispose();
  });

  test('旧连接请求失败时不能覆盖新会话的错误/成功状态', () async {
    final ble = _FakeBleManager();
    final repository = _FakeRepository();
    final oldStatus = Completer<DeviceStatus>();
    var statusCalls = 0;
    repository.onGetStatus = (_) {
      statusCalls++;
      if (statusCalls == 1) return Future.value(_status('initial'));
      if (statusCalls == 2) return oldStatus.future;
      return Future.value(_status('current'));
    };
    final controller = MimiVentController(
      bleManager: ble,
      deviceRepository: repository,
    );
    final device = BluetoothDevice.fromId('device-id');

    await controller.connect(device);
    final oldConnect = controller.connect(device);
    await Future<void>.delayed(Duration.zero);
    ble.setConnected(false);
    await controller.connect(device);
    expect(controller.lastError, isNull);

    oldStatus.completeError(StateError('旧会话请求失败'));
    await oldConnect;

    expect(controller.status?.firmware, 'current');
    expect(controller.lastError, isNull);
    await controller.closeBluetoothSession();
    controller.dispose();
  });

  test('控制器销毁后返回的旧读取不再通知页面', () async {
    final ble = _FakeBleManager();
    final repository = _FakeRepository();
    final delayed = Completer<DeviceStatus>();
    var statusCalls = 0;
    repository.onGetStatus = (_) {
      statusCalls++;
      return statusCalls == 1
          ? Future.value(_status('connected'))
          : delayed.future;
    };
    final controller = MimiVentController(
      bleManager: ble,
      deviceRepository: repository,
    );
    await controller.connect(BluetoothDevice.fromId('dispose-device'));
    var notifications = 0;
    controller.addListener(() => notifications++);
    final refresh = controller.refresh();
    await Future<void>.delayed(Duration.zero);
    controller.dispose();
    final countAtDispose = notifications;

    delayed.complete(_status('late-response'));
    await refresh;
    await Future<void>.delayed(Duration.zero);

    expect(notifications, countAtDispose);
  });

  test('设备状态响应无效后暂停控制，成功刷新后恢复', () async {
    final ble = _FakeBleManager();
    final repository = _FakeRepository();
    var invalidResponse = false;
    repository.onGetStatus = (_) async {
      if (invalidResponse) throw const FormatException('状态字段缺失');
      return _status('0.2.0');
    };
    final controller = MimiVentController(
      bleManager: ble,
      deviceRepository: repository,
    );
    await controller.connect(BluetoothDevice.fromId('invalid-status-device'));

    invalidResponse = true;
    await controller.refresh();
    expect(controller.statusInvalid, isTrue);
    await expectLater(controller.setAuto(), throwsStateError);
    expect(repository.setAutoCalls, 0);

    invalidResponse = false;
    await controller.refresh();
    expect(controller.statusInvalid, isFalse);
    await controller.setAuto();
    expect(repository.setAutoCalls, 1);

    await controller.closeBluetoothSession();
    controller.dispose();
  });

  test('断连后返回的旧环境配置不覆盖重连后的配置', () async {
    final ble = _FakeBleManager();
    final repository = _FakeRepository();
    final oldSettings = Completer<TimingSettings>();
    var settingsCalls = 0;
    repository.onGetSettings = (_) {
      settingsCalls++;
      if (settingsCalls == 2) return oldSettings.future;
      return Future.value(_settings(settingsCalls == 1 ? 300000 : 120000));
    };
    final controller = MimiVentController(
      bleManager: ble,
      deviceRepository: repository,
    );
    final device = BluetoothDevice.fromId('settings-device');

    await controller.connect(device);
    final oldLoad = controller.loadSettings();
    await Future<void>.delayed(Duration.zero);
    ble.setConnected(false);
    await controller.connect(device);
    expect(controller.settings?.pauseMs, 120000);

    oldSettings.complete(_settings(60000));
    await oldLoad;
    expect(controller.settings?.pauseMs, 120000);

    await controller.closeBluetoothSession();
    controller.dispose();
  });

  test('持续关闭两步命令跨会话时不会向新连接发送确认命令', () async {
    final ble = _FakeBleManager();
    final repository = _FakeRepository();
    final prepare = Completer<void>();
    repository.onArmLockOff = (_) => prepare.future;
    final controller = MimiVentController(
      bleManager: ble,
      deviceRepository: repository,
    );
    final device = BluetoothDevice.fromId('lock-device');
    await controller.connect(device);

    final operation = controller.enableLockOff();
    await Future<void>.delayed(Duration.zero);
    ble.setConnected(false);
    await controller.connect(device);
    prepare.complete();

    await expectLater(operation, throwsStateError);
    expect(repository.confirmLockOffCalls, 0);
    expect(controller.lastError, isNull);
    await controller.closeBluetoothSession();
    controller.dispose();
  });

  test('串行队列拒绝等待期间已经过期的请求并继续处理后续请求', () async {
    final queue = BleRequestQueue();
    final firstResponse = Completer<String>();
    var session = 1;
    var sent = 0;
    final first = queue.enqueue<String>(
      isSessionCurrent: () => session == 1,
      send: () {
        sent++;
        return firstResponse.future;
      },
    );
    await Future<void>.delayed(Duration.zero);
    final stale = queue.enqueue<String>(
      isSessionCurrent: () => session == 1,
      send: () async {
        sent++;
        return 'stale';
      },
    );
    session = 2;
    firstResponse.complete('first');

    expect(await first, isA<BleRequestSucceeded<String>>());
    final staleResult = await stale;
    expect(staleResult, isA<BleRequestRejected<String>>());
    expect(
        (staleResult as BleRequestRejected<String>).error, isA<StateError>());
    expect(sent, 1);

    final fresh = await queue.enqueue<String>(
      isSessionCurrent: () => session == 2,
      send: () async {
        sent++;
        return 'fresh';
      },
    );
    expect(fresh, isA<BleRequestSucceeded<String>>());
    expect((fresh as BleRequestSucceeded<String>).value, 'fresh');
    expect(sent, 2);
  });

  test('乐观更新在确定未发送时立即回滚旧状态，结果未知时保留待核对而不误回滚', () async {
    final gateway = _FakeNasGateway();
    final controller = MimiVentController(
        bleManager: _FakeBleManager(),
        deviceRepository: _FakeRepository(),
        nasGatewayTransport: gateway);
    addTearDown(controller.dispose);
    await controller.activateNasMqtt(_binding());
    expect(controller.status?.mode, 'auto');
    expect(controller.status?.fan, isFalse);

    // 1) 明确未发送（DEVICE_OFFLINE + commandPublished: false），即使刷新快照暂未完成也必须先恢复旧状态
    gateway.pendingRead = Completer<NasGatewayHttpResult?>();
    gateway.writeResult = const NasGatewayHttpResult(
        503,
        {
          'error': 'DEVICE_OFFLINE',
          'commandPublished': false,
          'resultUnknown': false,
          'message': '设备离线',
        },
        commandOutcomeKnown: true);
    await expectLater(controller.exhaust(), throwsStateError);
    expect(controller.hasPendingNasMqttRequest, isFalse);
    expect(controller.status?.mode, 'auto');
    expect(controller.status?.fan, isFalse);
    expect(controller.nasStateStale, isTrue);

    // 失败后补读必须在 _endPending() 之后发起，不能被旧 revision 丢弃。
    gateway.pendingRead!.complete(NasGatewayHttpResult(200, {
      ..._gatewayState(),
      'mode': 'timed_off',
      'stateAgeMs': 0,
    }));
    await Future<void>.delayed(Duration.zero);
    expect(controller.status?.mode, 'timed_off');
    expect(controller.nasStateStale, isFalse);

    // 2) 结果未知（504 resultUnknown）时保留待确认，不得当作未发生悄悄清掉 pending；新请求写入 path 与摘要
    gateway.pendingRead = null;
    gateway.writeResult = const NasGatewayHttpResult(
        504,
        {
          'error': 'GATEWAY_RESULT_UNKNOWN',
          'resultUnknown': true,
          'commandPublished': true,
        },
        commandOutcomeKnown: false);
    await expectLater(controller.exhaust(), throwsStateError);
    expect(controller.hasPendingNasMqttRequest, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(NasPendingRequestStore.readPath(prefs, _binding()), '/api/timed');
    expect(NasPendingRequestStore.readDigest(prefs, _binding()), isNotNull);
    expect(gateway.writeCalls, 2);
  });
}

WifiBinding _binding() => WifiBinding(
      deviceId: '0123456789abcdef0123456789abcdef',
      tokenId: 'abcdef0123456789abcdef0123456789',
      token: List.filled(43, 'A').join(),
      pin: List.filled(64, 'a').join(),
      host: '192.168.2.5',
      clientId: 'test-client',
      state: 'active',
    );

Map<String, dynamic> _gatewayState() => {
      'deviceId': _binding().deviceId,
      // P2：Gateway 返回手机实例标识 appInstanceId（binding.tokenId 保存的就是它）。
      'appInstanceId': _binding().tokenId,
      'role': 'admin',
      'bindingState': 'active',
      'protocolVersion': 1,
      'fan': false,
      'pir': false,
      'mode': 'auto',
      'phase': 'armed',
      'activeProfile': 'production',
      'viewProfile': 'production',
      'fanRunMs': 0,
      'remainingMs': 0,
      'durationMs': 0,
      'phaseDurationMs': 0,
      'startupCooldownMs': 30000,
      'leaveConfirmMs': 30000,
      'autoExhaustMs': 120000,
      'manualExhaustMs': 60000,
      'pauseMs': 300000,
      'firmware': '0.7.1',
      'stateFreshness': 'fresh',
      'stale': false,
    };

class _FakeNasGateway extends NasGatewayTransport {
  Future<Map<String, dynamic>> Function(String path)? onReadPath;
  @override
  Future<Map<String, dynamic>> readPath(WifiBinding binding, String path) =>
      onReadPath?.call(path) ?? Future.error(UnimplementedError('readPath'));
  int readCalls = 0;
  int writeCalls = 0;
  int queryCalls = 0;
  bool writeUnknown = false;
  NasGatewayHttpResult? writeResult;
  NasGatewayHttpResult? queryResult;
  Future<NasGatewayHttpResult?> Function()? onWrite;
  Completer<NasGatewayHttpResult?>? pendingRead;
  Map<String, dynamic> state = _gatewayState();

  @override
  Future<NasGatewayHttpResult?> tryReadState(WifiBinding binding) {
    readCalls++;
    return pendingRead?.future ??
        Future.value(NasGatewayHttpResult(200, state));
  }

  @override
  Future<NasGatewayHttpResult?> tryWrite(WifiBinding binding,
      {required String path,
      required String body,
      required String requestId}) async {
    writeCalls++;
    if (onWrite != null) return onWrite!();
    if (writeResult != null) return writeResult;
    return writeUnknown
        ? const NasGatewayHttpResult(504, {
            'error': 'GATEWAY_RESULT_UNKNOWN',
            'resultUnknown': true,
          })
        : const NasGatewayHttpResult(200, {'ok': true});
  }

  @override
  Future<NasGatewayHttpResult?> queryRequest(
      WifiBinding binding, String requestId) async {
    queryCalls++;
    return queryResult;
  }
}

DeviceStatus _status(String firmware) => DeviceStatus(
      fan: false,
      pir: false,
      mode: 'auto',
      phase: 'armed',
      activeProfile: TimingProfile.production,
      viewProfile: TimingProfile.production,
      fanRunMs: 0,
      remainingMs: 0,
      durationMs: 0,
      phaseDurationMs: 0,
      startupCooldownMs: 30000,
      leaveConfirmMs: 30000,
      autoExhaustMs: 120000,
      manualExhaustMs: 60000,
      pauseMs: 300000,
      firmware: firmware,
    );

TimingSettings _settings(int pauseMs) => TimingSettings(
      startupCooldownMs: 30000,
      leaveConfirmMs: 30000,
      autoExhaustMs: 120000,
      manualExhaustMs: 60000,
      pauseMs: pauseMs,
    );

class _FakeRepository implements DeviceRepository {
  Future<DeviceStatus> Function(TimingProfile profile)? onGetStatus;
  Future<TimingSettings> Function(TimingProfile profile)? onGetSettings;
  Future<void> Function(TimingProfile profile)? onArmLockOff;
  Future<void> Function(TimingProfile profile)? onSyncClock;
  Future<Map<String, dynamic>> Function(TimingProfile profile)? onRange;
  int settingsCalls = 0;

  @override
  Future<Map<String, dynamic>> getStatisticsRange(
    TimingProfile profile, {
    required int from,
    required int to,
    required int tzOffsetSeconds,
  }) =>
      onRange?.call(profile) ??
      Future<Map<String, dynamic>>.error(UnimplementedError('range 未在本用例启用'));
  int confirmLockOffCalls = 0;
  int setAutoCalls = 0;

  @override
  Future<Map<String, dynamic>> getStatistics(
    TimingProfile profile,
    String range, {
    int offset = 0,
  }) async =>
      <String, dynamic>{};

  @override
  Future<DeviceEventPage> queryEvents(
          TimingProfile profile, DeviceEventQuery query) async =>
      const DeviceEventPage(
        events: [],
        offset: 0,
        nextOffset: 0,
        total: 0,
        hasMore: false,
      );

  @override
  Future<void> syncClock(TimingProfile profile) async {
    await onSyncClock?.call(profile);
  }

  @override
  Future<DeviceStatus> getStatus(TimingProfile profile) =>
      onGetStatus?.call(profile) ?? Future.value(_status('default'));
  @override
  Future<TimingSettings> getSettings(TimingProfile profile) async {
    settingsCalls++;
    return onGetSettings?.call(profile) ??
        const TimingSettings(
          startupCooldownMs: 30000,
          leaveConfirmMs: 30000,
          autoExhaustMs: 120000,
          manualExhaustMs: 60000,
          pauseMs: 300000,
        );
  }

  @override
  Future<void> armLockOff(TimingProfile profile) async {
    final handler = onArmLockOff;
    if (handler != null) await handler(profile);
  }

  @override
  Future<void> cancelLockOff(TimingProfile profile) async {}
  @override
  Future<void> confirmLockOff(TimingProfile profile,
      {bool replace = false}) async {
    confirmLockOffCalls++;
  }

  @override
  Future<void> resetSettings(TimingProfile profile) async {}
  @override
  Future<void> saveSettings(
      TimingProfile profile, TimingSettings settings) async {}
  @override
  Future<void> setAuto(TimingProfile profile,
      {bool replace = false, bool switchProfile = false}) async {
    setAutoCalls++;
  }

  @override
  Future<void> startFanTest(TimingProfile profile,
      {bool replace = false}) async {}
  @override
  Future<void> startPause(TimingProfile profile,
      {bool replace = false}) async {}
  @override
  Future<void> startTimed(TimingProfile profile,
      {bool replace = false}) async {}
}

class _FakeBleManager extends MimiVentBleManager {
  bool _disposed = false;
  String deviceIdentity = 'device-a';
  @override
  String? get connectedDeviceId => isConnected ? deviceIdentity : null;

  void setConnected(bool connected) {
    connectionStatus = connected
        ? BleConnectionStatus.connected
        : BleConnectionStatus.disconnected;
    if (!_disposed) notifyListeners();
  }

  @override
  Future<void> connect(BluetoothDevice device) async => setConnected(true);

  @override
  Future<void> stopScan() async {
    if (isScanning) setConnected(false);
  }

  @override
  Future<void> disconnect() async => setConnected(false);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
