import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mimivent_app/features/local_network/member_invitation.dart';

void main() {
  final invite = MemberInvitation(
      'https://home.example.test:8444', 'a' * 64, 'b' * 43, 'c' * 32);
  test('成员邀请保持原有编码，拒绝配置串、错误协议和残缺字段', () {
    expect(MemberInvitation.parse(invite.encoded)?.encoded, invite.encoded);
    for (final text in [
      'mimivent://setup',
      'not an invite',
      MemberInvitation('http://home.example.test', invite.pin, invite.code,
              invite.deviceId)
          .encoded,
      MemberInvitation(invite.url, 'bad', invite.code, invite.deviceId).encoded,
      MemberInvitation(invite.url, invite.pin, '', invite.deviceId).encoded,
      MemberInvitation(invite.url, invite.pin, invite.code, 'short').encoded
    ]) {
      expect(MemberInvitation.parse(text), isNull);
    }
  });

  Future<void> show(WidgetTester t, Widget dialog) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
        home: MediaQuery(
            data: const MediaQueryData(
                size: Size(320, 640), textScaler: TextScaler.linear(1.6)),
            child: Scaffold(body: dialog))));
    await t.pumpAndSettle();
  }

  testWidgets('小屏大字下先验证加入码，扫码后可填写手机名称', (t) async {
    await show(t, MemberJoinDialog(scan: (_) async => invite.encoded));
    FilledButton button() => t.widget(find.widgetWithText(FilledButton, '加入'));
    expect(t.widget<TextField>(find.byType(TextField)).obscureText, isFalse);
    expect(button().onPressed, isNull);
    await t.enterText(find.byType(TextField), 'invalid');
    await t.pumpAndSettle();
    expect(button().onPressed, isNull);
    expect(find.textContaining('请使用完整'), findsOneWidget);
    await t.ensureVisible(find.text('扫描邀请二维码'));
    await t.tap(find.text('扫描邀请二维码'));
    await t.pumpAndSettle();
    expect(find.text(invite.url), findsOneWidget);
    expect(find.text('设备 cccccccc'), findsOneWidget);
    expect(button().onPressed, isNotNull);
    await t.enterText(find.byType(TextField).last, '客厅手机');
    await t.ensureVisible(find.text('更换邀请'));
    await t.tap(find.text('更换邀请'));
    await t.pumpAndSettle();
    expect(button().onPressed, isNull);
    expect(find.text(invite.url), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('成员扫码不将网关配置或邀请写进输入框，误扫后仍可重试', (t) async {
    final gateway = 'mimivent://nas?host=gateway.invalid&gwPort=8444'
        '&pin=${invite.pin}&mqttPort=1883&mqttUser=demo&mqttPass=demo-only';
    final scans = <String?>[null, gateway, invite.encoded];
    await show(t, MemberJoinDialog(scan: (_) async => scans.removeAt(0)));
    final code = t.widget<TextField>(find.byType(TextField)).controller!;
    final changes = <String>[];
    code.addListener(() => changes.add(code.text));

    Future<void> scan() async {
      await t.ensureVisible(find.text('扫描邀请二维码'));
      await t.tap(find.text('扫描邀请二维码'));
      await t.pumpAndSettle();
    }

    await scan();
    expect(find.textContaining('请使用完整'), findsNothing);
    await scan();
    expect(find.textContaining('请使用完整'), findsOneWidget);
    expect(code.text, isEmpty);
    expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, '加入'))
            .onPressed,
        isNull);
    await scan();
    expect(find.text('确认加入设备'), findsOneWidget);
    expect(find.text(invite.url), findsOneWidget);
    expect(changes.where((text) => text.isNotEmpty), isEmpty);
  });

  testWidgets('邀请不展示长串，复制失败不报成功，再次复制使用同一份码', (t) async {
    var failed = true;
    String? copied;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        if (failed) throw PlatformException(code: 'unavailable');
        copied = call.arguments['text'] as String;
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await show(
        t,
        MemberInviteDialog(
            invitation: invite, expiresAt: DateTime(2026, 12, 14, 9, 5)));
    expect(find.text(invite.encoded), findsNothing);
    expect(find.textContaining('09:05'), findsOneWidget);
    for (final value in [true, false]) {
      failed = value;
      await t.ensureVisible(find.text('复制加入码'));
      await t.tap(find.text('复制加入码'));
      await t.pumpAndSettle();
      expect(find.text('加入码已复制'), failed ? findsNothing : findsOneWidget);
      expect(copied, failed ? isNull : invite.encoded);
    }
  });
}
