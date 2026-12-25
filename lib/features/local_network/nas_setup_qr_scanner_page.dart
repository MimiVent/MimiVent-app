import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'nas_setup_config.dart';

/// 支持实时相机扫码，也支持从手机截图/图片文件识别二维码。
class NasSetupQrScannerPage extends StatefulWidget {
  const NasSetupQrScannerPage({super.key, this.rawMode = false});

  /// true 时只返回扫描到的原始文本（用于“加入码”），不解析 NAS 配置。
  final bool rawMode;

  @override
  State<NasSetupQrScannerPage> createState() => _NasSetupQrScannerPageState();
}

class _NasSetupQrScannerPageState extends State<NasSetupQrScannerPage>
    with WidgetsBindingObserver {
  final MobileScannerController _scanner = MobileScannerController(
    // 文件选择器回到前台时，不能让插件和图片识别流程同时启动相机。
    autoStart: false,
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  late Future<void> _cameraStart;
  Completer<String?>? _imageCapture;
  bool _handling = false;
  bool _choosingImage = false;
  String? _error;

  bool get _current => mounted && ModalRoute.of(context)?.isCurrent == true;
  bool get _foreground =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _cameraStart = _startCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _imageCapture?.complete(null);
    // mobile_scanner 3.5.0 的 MobileScanner 会释放传入的控制器。
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // MobileScanner 在 inactive 时仍会停相机，恢复由页面统一处理。
    if (state == AppLifecycleState.resumed) _resumeCamera();
  }

  void _resumeCamera() {
    if (!_current || _handling || _choosingImage || _scanner.isStarting) return;
    _cameraStart = _startCamera();
  }

  Future<void> _startCamera() async {
    if (!_foreground) return;
    try {
      await _scanner.start();
      if (!mounted || !_foreground) await _scanner.stop();
    } catch (_) {
      if (_current) {
        setState(() => _error ??= '无法启动相机，请检查相机权限或选择二维码图片');
      }
    }
  }

  void _onDetect(BarcodeCapture capture) {
    final value = capture.barcodes
        .map((barcode) => barcode.rawValue)
        .whereType<String>()
        .where((text) => text.trim().isNotEmpty)
        .firstOrNull;
    // 插件用同一个事件流返回实时扫码和图片结果，每张图只消费一次。
    if (_choosingImage) {
      _imageCapture?.complete(value);
      _imageCapture = null;
    } else if (value != null) {
      _accept(value);
    }
  }

  Future<void> _accept(String? value) async {
    if (_handling || !_current) return;
    if (value == null) {
      setState(() => _error = '图片中没有识别到二维码');
      return;
    }
    setState(() {
      _handling = true;
      _error = null;
    });
    try {
      if (widget.rawMode) {
        Navigator.pop(context, value);
        return;
      }
      final config = NasSetupConfig.parse(value);
      if (!_choosingImage) await _scanner.stop();
      if (mounted && _current) Navigator.of(context).pop(config);
    } on FormatException catch (error) {
      setState(() {
        _handling = false;
        _error = error.message;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _handling = false;
          _error = '读取二维码失败，请重试或选择清晰的截图';
        });
      }
    }
  }

  Future<void> _chooseImage() async {
    if (_choosingImage || _handling) return;
    setState(() => _choosingImage = true);
    try {
      await _cameraStart;
      if (!_current) return;
      await _scanner.stop();
      if (!_current) return;
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
        withData: false,
      );
      if (!_current || result == null) return;
      final path = result.files.single.path;
      if (path == null || path.isEmpty) {
        setState(() => _error = '无法读取所选图片，请保存图片到手机后重试');
        return;
      }
      setState(() => _error = null);
      final capture = Completer<String?>();
      _imageCapture = capture;
      final found = await _scanner.analyzeImage(path);
      if (!_current) return;
      final rawValue = found
          ? await capture.future
              .timeout(const Duration(seconds: 5), onTimeout: () => null)
          : null;
      await _accept(rawValue);
    } catch (_) {
      if (_current) setState(() => _error = '无法识别这张图片，请选择包含完整二维码的截图');
    } finally {
      _imageCapture = null;
      if (_current && !_handling) {
        setState(() => _choosingImage = false);
        _resumeCamera();
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.rawMode ? '扫描成员邀请' : '导入网关配置')),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MobileScanner(controller: _scanner, onDetect: _onDetect),
                    Center(
                      child: Container(
                        width: 264,
                        height: 264,
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.white, width: 3),
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                    ),
                    if (_handling)
                      const Center(child: CircularProgressIndicator()),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(widget.rawMode
                        ? '扫描另一部手机生成的成员邀请二维码，或选择邀请截图。'
                        : '扫描网关部署页生成的 MimiVent 二维码，自动导入网关与 MQTT 配置。'),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed:
                          _handling || _choosingImage ? null : _chooseImage,
                      icon: const Icon(Icons.image_outlined),
                      label: const Text('从相册或文件选择二维码图片'),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(_error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    ],
                    const SizedBox(height: 4),
                    Text(
                        widget.rawMode
                            ? '邀请仅供家庭成员使用，请勿公开分享。'
                            : '二维码包含网关配置，请勿公开分享。',
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
