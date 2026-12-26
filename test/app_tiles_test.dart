import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mimivent_app/shared/widgets/app_tiles.dart';

void main() {
  testWidgets('AppListTile 支持禁用、选中、切换与大字体卸载不触发异常', (tester) async {
    var tapped = 0;
    var enabledSwitch = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppListTile(
                    leading: const Icon(Icons.wifi),
                    title: const Text('可点击项：比较长的标题文本在大字体下应当自动换行'),
                    subtitle: const Text('副标题内容'),
                    trailing: const Icon(Icons.chevron_right),
                    selected: true,
                    onTap: () => tapped++,
                  ),
                  AppListTile(
                    title: const Text('禁用项'),
                    enabled: false,
                    onTap: () => tapped++,
                  ),
                  AppSwitchListTile(
                    title: const Text('开关项'),
                    subtitle: const Text('点整行也能切换'),
                    value: enabledSwitch,
                    onChanged: (value) =>
                        setState(() => enabledSwitch = value),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('禁用项'));
    expect(tapped, 0);

    await tester.tap(find.textContaining('可点击项'));
    expect(tapped, 1);

    await tester.tap(find.text('开关项'));
    await tester.pump();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('AppExpansionTile 展开、收起与卸载不触发生命周期断言', (tester) async {
    final events = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppExpansionTile(
            key: const PageStorageKey('test-expand'),
            title: const Text('高级参数'),
            subtitle: const Text('默认收起'),
            onExpansionChanged: events.add,
            children: const [
              AppListTile(title: Text('内部条目')),
            ],
          ),
        ),
      ),
    );

    expect(find.text('内部条目'), findsNothing);
    await tester.tap(find.text('高级参数'));
    await tester.pumpAndSettle();
    expect(find.text('内部条目'), findsOneWidget);
    expect(events, [true]);

    await tester.tap(find.text('高级参数'));
    await tester.pumpAndSettle();
    expect(find.text('内部条目'), findsNothing);
    expect(events, [true, false]);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
