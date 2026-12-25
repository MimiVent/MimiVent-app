import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mimivent_app/features/local_network/member_invitation.dart';
import 'package:mimivent_app/features/local_network/nas_setup_config.dart';
import 'package:mimivent_app/features/local_network/nas_setup_qr_scanner_page.dart';

const _channel = 'dev.steenbakker.mobile_scanner/scanner';
final _image = FilePickerResult([
  PlatformFile(name: 'qr.png', path: '/test/qr.png', size: 100),
]);

class _Picker extends FilePicker {
  Future<FilePickerResult?> result = Future.value(_image);

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) =>
      result;
}

void main() {
  final invite = MemberInvitation(
    'https://home.example.test:8444',
    'a' * 64,
    'b' * 43,
    'c' * 32,
  ).encoded;
  final gateway = 'mimivent://nas?host=gateway.invalid&gwPort=8444'
      '&pin=${'a' * 64}&mqttPort=1883&mqttUser=demo&mqttPass=demo-only';
  late _Picker picker;
  late MockStreamHandlerEventSink events;
  late Future<bool> Function() analyze;
  late int starts;
  late bool failStart;
  Object? result;

  void emit(String raw) {
    events.success({
      'name': 'barcode',
      'data': [
        {'format': 256, 'type': 0, 'rawValue': raw},
      ],
    });
  }

  Future<void> open(WidgetTester t, {bool rawMode = true}) async {
    final previous = FilePicker.platform;
    picker = _Picker();
    FilePicker.platform = picker;
    addTearDown(() => FilePicker.platform = previous);
    starts = 0;
    failStart = false;
    result = null;
    analyze = () async => false;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockStreamHandler(
      const EventChannel('$_channel/event'),
      MockStreamHandler.inline(onListen: (_, sink) {
        events = sink;
      }),
    );
    messenger.setMockMethodCallHandler(const MethodChannel('$_channel/method'),
        (call) async {
      switch (call.method) {
        case 'state':
          return 1;
        case 'start':
          starts++;
          if (failStart) throw PlatformException(code: 'camera-unavailable');
          return {
            'textureId': starts,
            'size': {'width': 480.0, 'height': 640.0},
          };
        case 'analyzeImage':
          return analyze();
        default:
          return null;
      }
    });
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    Navigator.of(t.element(find.byType(Scaffold)))
        .push<Object>(MaterialPageRoute(
          builder: (_) => NasSetupQrScannerPage(rawMode: rawMode),
        ))
        .then((value) => result = value);
    await t.pumpAndSettle();
    expect(starts, 1);
  }

  Future<void> choose(WidgetTester t) async {
    await t.tap(find.text('从相册或文件选择二维码图片'));
    await t.pumpAndSettle();
  }

  testWidgets('成员截图识别成功直接返回，不受相机无法重启影响', (t) async {
    await open(t);
    failStart = true;
    analyze = () async {
      emit(invite);
      return true;
    };
    await choose(t);
    expect(result, invite);
    expect(starts, 1);
  });

  testWidgets('选图期间回到前台不抢先启动相机，网关截图仍按配置返回', (t) async {
    await open(t, rawMode: false);
    final selection = Completer<FilePickerResult?>();
    picker.result = selection.future;
    await choose(t);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(starts, 1);
    analyze = () async {
      emit(gateway);
      return true;
    };
    selection.complete(_image);
    await t.pumpAndSettle();
    expect((result as NasSetupConfig).host, 'gateway.invalid');
    expect(starts, 1);
  });

  testWidgets('取消选图时若仍在后台，只在回到前台后恢复实时扫码', (t) async {
    await open(t);
    final selection = Completer<FilePickerResult?>();
    picker.result = selection.future;
    await choose(t);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    selection.complete(null);
    await t.pump();
    expect(starts, 1);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(starts, 2);
    emit(invite);
    await t.pumpAndSettle();
    expect(result, invite);
  });

  testWidgets('图片无二维码或识别异常后恢复相机，仍可重新选图', (t) async {
    await open(t);
    await choose(t);
    expect(find.text('图片中没有识别到二维码'), findsOneWidget);
    expect(starts, 2);
    analyze = () async => throw PlatformException(code: 'image-error');
    await choose(t);
    expect(find.textContaining('无法识别这张图片'), findsOneWidget);
    expect(starts, 3);
    analyze = () async {
      emit(invite);
      return true;
    };
    await choose(t);
    expect(result, invite);
    expect(starts, 3);
  });

  testWidgets('网关入口误扫邀请时，恢复相机失败不掩盖校验提示', (t) async {
    await open(t, rawMode: false);
    analyze = () async {
      emit(invite);
      return true;
    };
    failStart = true;
    await choose(t);
    expect(result, isNull);
    expect(find.textContaining('不是有效的 MimiVent NAS 配置'), findsOneWidget);
    expect(starts, 2);
  });

  testWidgets('识别过程中退出扫码页，不再重启相机或返回晚到的结果', (t) async {
    await open(t);
    final pending = Completer<bool>();
    analyze = () => pending.future;
    await choose(t);
    await t.pageBack();
    await t.pumpAndSettle();
    pending.complete(false);
    await t.pumpAndSettle();
    expect(result, isNull);
    expect(starts, 1);
    expect(t.takeException(), isNull);
  });
}
