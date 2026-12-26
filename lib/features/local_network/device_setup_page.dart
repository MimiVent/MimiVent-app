import 'dart:convert';
import 'package:flutter/material.dart';
import '../../ble/mimivent_ble_manager.dart';
import '../../shared/widgets/app_tiles.dart';
import '../wifi_provisioning/wifi_provisioning_page.dart';
import 'device_setup.dart';
import 'wifi_binding_and_nas_page.dart';

class DeviceSetupPage extends StatefulWidget {
  const DeviceSetupPage(
      {super.key, required this.ble, required this.capabilities});
  final MimiVentBleManager ble;
  final Set<String> capabilities;
  @override
  State<DeviceSetupPage> createState() => _DeviceSetupPageState();
}

class _DeviceSetupPageState extends State<DeviceSetupPage> {
  late final String? _id;
  DeviceSetup? _result;
  bool _lost = false;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _id = widget.ble.connectedDeviceId;
    widget.ble.addListener(_checkLink);
    _refresh();
  }

  bool get _current =>
      mounted &&
      !_lost &&
      _id != null &&
      widget.ble.isConnected &&
      widget.ble.connectedDeviceId == _id;

  void _checkLink() {
    if (!_lost && !_current) setState(() => _lost = true);
  }

  @override
  void dispose() {
    widget.ble.removeListener(_checkLink);
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!_current) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final result = await DeviceSetup.probe(
        capabilities: widget.capabilities,
        hasWifiService: widget.ble.hasWifiProvisioningService,
        read: (op) async {
          final response = await widget.ble.requestWifi({'op': op});
          final body = jsonDecode(response.body);
          // 失败的配网也会携带上次错误，应允许用户重新选网。
          if (response.statusCode != 200 ||
              body is! Map<String, dynamic> ||
              (body['error'] != null &&
                  !(op == 'wifi.status' && body['state'] is String))) {
            throw StateError('设备状态不可用');
          }
          return body;
        },
        current: () => _current && !widget.ble.isOtaExclusive,
      );
      if (_current) setState(() => _result = result);
    } catch (_) {
      if (_current) {
        setState(() {
          _failed = true;
          _result = null;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(
      {bool wifi = false, bool scan = false, bool join = false}) async {
    if (!_current || _loading || widget.ble.isOtaExclusive) return;
    final switchChannel =
        await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => wifi
          ? WifiProvisioningPage(ble: widget.ble, networkOnly: true)
          : WifiBindingAndNasPage(
              ble: widget.ble, scanOnOpen: scan, joinOnOpen: join),
    ));
    if (!mounted) return;
    if (switchChannel == true) {
      Navigator.pop(context, true);
      return;
    }
    if (_current) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final connected = _current;
    final busy = _loading && connected;
    final target = switch (result?.target) {
      SetupTarget.bluetooth => '蓝牙版',
      SetupTarget.nas => '家庭 NAS 版',
      SetupTarget.remote => '远程版',
      _ => 'MimiVent',
    };
    final next = result?.next ?? SetupNext.retry;
    final network = result?.target == SetupTarget.nas ||
        result?.target == SetupTarget.remote;
    final title = !connected
        ? '蓝牙连接已变化'
        : busy
            ? '正在识别设备'
            : _failed
                ? '暂时无法读取设备状态'
                : target;
    final tip = !connected
        ? '请返回首页，重新连接要设置的设备。'
        : busy
            ? '首次连接时，请确认系统蓝牙配对提示。'
            : switch (next) {
                SetupNext.finish => '蓝牙已连接，可以直接控制设备和查看统计。',
                SetupNext.wifi => '选择设备附近的 2.4 GHz 网络。连接后再设置网关。',
                SetupNext.scan => result?.target == SetupTarget.remote
                    ? '请准备管理员生成的远程配置码。'
                    : '请在家庭局域网打开 NAS 的配置页，准备网关配置码。',
                SetupNext.verify => '设备已连接网关。请核对这部手机的访问权限和实时状态。',
                SetupNext.retry => _failed
                    ? '请检查蓝牙配对和设备连接后重试。'
                    : network
                        ? '请等待连接完成后刷新，或在网关高级设置中检查配置。'
                        : '未能确认固件能力。可以继续使用蓝牙，或检查固件版本后重试。',
              };
    return Scaffold(
      appBar: AppBar(title: const Text('添加设备')),
      body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(20), children: [
        Text(title, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 10),
        Text(tip),
        const SizedBox(height: 24),
        if (busy) const LinearProgressIndicator(),
        if (connected && !busy) ...[
          _step(Icons.bluetooth, '蓝牙', widget.ble.connectedName, true),
          if (network) ...[
            _step(
                Icons.wifi,
                '设备 WiFi',
                result?.wifi == true
                    ? '已连接'
                    : result?.wifi == false
                        ? '尚未连接'
                        : '状态待确认',
                result?.wifi == true),
            _step(Icons.hub_outlined, '网关', result?.gateway?.message ?? '待检查',
                next == SetupNext.verify),
          ],
        ],
        const SizedBox(height: 24),
        if (!connected || next == SetupNext.finish)
          FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('返回首页'))
        else if (!busy) ...[
          FilledButton.icon(
            onPressed: () => switch (next) {
              SetupNext.wifi => _open(wifi: true),
              SetupNext.scan => _open(scan: true),
              SetupNext.verify => _open(),
              _ => _refresh(),
            },
            icon: Icon(next == SetupNext.scan
                ? Icons.qr_code_scanner
                : next == SetupNext.retry
                    ? Icons.refresh
                    : Icons.arrow_forward),
            label: Text(switch (next) {
              SetupNext.wifi => '连接 WiFi',
              SetupNext.scan => '扫描或导入配置码',
              SetupNext.verify => '检查手机授权',
              _ => '重新检查',
            }),
          ),
          if (network)
            TextButton(
                onPressed: () => _open(join: true),
                child: const Text('我有加入码')),
          if (network && next != SetupNext.verify)
            TextButton(
                onPressed: () => _open(), child: const Text('网关高级设置')),
          if (result?.wifi == true)
            TextButton(
                onPressed: () => _open(wifi: true),
                child: const Text('更换 WiFi')),
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('暂时使用蓝牙')),
        ],
      ])),
    );
  }

  Widget _step(IconData icon, String label, String message, bool done) =>
      AppListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon),
        title: Text(label),
        subtitle: Text(message),
        trailing: done
            ? Icon(Icons.check_circle,
                color: Theme.of(context).colorScheme.primary)
            : null,
      );
}
