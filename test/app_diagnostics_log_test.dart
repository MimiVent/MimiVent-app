import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mimivent_app/core/diagnostics/app_diagnostics_log.dart';
import 'package:mimivent_app/features/diagnostics/diagnostics_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('状态原始抓取可手动停止，并记录抓取开关事件', () async {
    final log = AppDiagnosticsLog();
    await log.initialize();

    log.startStatusPollCapture();
    expect(log.isCapturingStatusPolls, isTrue);

    log.stopStatusPollCapture();
    expect(log.isCapturingStatusPolls, isFalse);
    expect(log.entries.map((entry) => entry.message),
        contains('已开启状态轮询原始抓取，五分钟后自动结束'));
    expect(
        log.entries.map((entry) => entry.message), contains('已手动结束状态轮询原始抓取'));

    await log.clear();
    log.dispose();
  });

  testWidgets('设备诊断页统一标题、展示本机概览与文字菜单，导出前提示敏感信息', (tester) async {
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    final log = AppDiagnosticsLog();
    await log.initialize();
    log.info('网关连接', '已收到远程状态快照');

    await tester.pumpWidget(MaterialApp(home: DiagnosticsPage(log: log)));
    await tester.pumpAndSettle();

    expect(find.text('设备诊断'), findsOneWidget);
    expect(find.textContaining('当前连接：'), findsOneWidget);
    expect(find.textContaining('本机诊断日志'), findsOneWidget);
    expect(find.text('导出'), findsOneWidget);

    // 导出前必须弹窗提示检查敏感信息，取消不写入剪贴板。
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    expect(find.text('导出诊断日志？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(copiedText, isNull);

    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认复制'));
    await tester.pump(const Duration(seconds: 4));
    expect(copiedText, contains('已收到远程状态快照'));

    // 其余操作在文字菜单中可直接辨识，无需靠猜图标。
    await tester.tap(find.byTooltip('更多诊断操作'));
    await tester.pumpAndSettle();
    expect(find.text('开始原始状态抓取（5 分钟）'), findsOneWidget);
    expect(find.text('清空本机日志'), findsOneWidget);

    await log.clear();
    log.dispose();
  });
}
