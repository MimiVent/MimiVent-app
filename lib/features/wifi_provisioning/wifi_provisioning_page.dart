import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../ble/mimivent_ble_manager.dart';
import '../../shared/widgets/top_toast.dart';
import '../local_network/nas_gateway_transport.dart';
import '../local_network/wifi_binding.dart';
import '../local_network/wifi_binding_controller.dart';
import '../local_network/wifi_binding_store.dart';
import '../local_network/wifi_binding_and_nas_page.dart';
import 'wifi_credentials.dart';
import 'wifi_network_picker.dart';

class WifiProvisioningPage extends StatefulWidget {
  const WifiProvisioningPage(
      {required this.ble, this.networkOnly = false, super.key});
  final bool networkOnly;
  final MimiVentBleManager ble;

  @override
  State<WifiProvisioningPage> createState() => _WifiProvisioningPageState();
}

class _WifiProvisioningPageState extends State<WifiProvisioningPage> {
  final _ssid = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _pickerOpen = false;
  final _random = Random.secure();
  WifiScanSnapshot? _lastSnapshot;
  Future<WifiScanSnapshot>? _scanFuture;
  String _state = 'loading';
  DateTime? _lastScanAt;
  String? _initialDevice;
  bool _linkChanged = false;
  void _checkLink() {
    if (_linkChanged || !mounted) return;
    if (!widget.ble.isConnected ||
        widget.ble.connectedDeviceId != _initialDevice) {
      setState(() => _linkChanged = true);
      _password.clear();
    }
  }

  static const _wifiScan = MethodChannel('mimivent/wifi_scan');

  @override
  void initState() {
    super.initState();
    _initialDevice = widget.ble.connectedDeviceId;
    widget.ble.addListener(_checkLink);
    _checkLink();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refresh());
    });
  }

  String? _ip;
  String? _connectedSsid;
  String? _error;
  bool _busy = false;
  bool _hidePassword = true;
  String? _bindingNotice;
  bool _bindingFailed = false;
  bool _bindingActive = false;
  bool _nasMqttReady = false;

  Future<String> _clientId() async {
    final prefs = await SharedPreferences.getInstance();
    const key = 'mimivent.wifi.client_id.v1';
    final old = prefs.getString(key);
    if (old != null && old.isNotEmpty) return old;
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    final value = 'c-$hex';
    await prefs.setString(key, value);
    return value;
  }

  String _requestId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0F) | 0x40;
    bytes[8] = (bytes[8] & 0x3F) | 0x80;
    final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<Map<String, dynamic>> _request(String op,
      {Map<String, dynamic> payload = const {},
      String? requestId,
      Map<String, dynamic> extra = const {}}) async {
    final clientId = await _clientId();
    if (!mounted || _linkChanged) {
      throw StateError('蓝牙连接已变化，请返回首页重新添加设备');
    }
    final response = await widget.ble.requestWifi({
      'clientId': clientId,
      'op': op,
      ...extra,
      if (requestId != null) 'requestId': requestId,
      if (payload.isNotEmpty) 'payload': payload,
    });
    if (!mounted || _linkChanged) throw StateError('蓝牙连接已变化，请重新检查网络');
    final value = jsonDecode(response.body);
    if (value is! Map<String, dynamic>) {
      throw const FormatException('设备返回的 WiFi 响应无效');
    }
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        (value.containsKey('error') &&
            !(op == 'wifi.status' && value['state'] is String))) {
      throw StateError(value['error']?.toString() ?? '请求失败');
    }
    return value;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!mounted || _busy || _linkChanged) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (_state == 'loading' || _state == 'connecting') _state = 'unknown';
      if (mounted) {
        setState(() => _error = error is PlatformException
            ? error.message ?? '操作未完成'
            : error.toString().replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<WifiScanSnapshot> _scan() =>
      _scanFuture ??= _scanPhone().whenComplete(() => _scanFuture = null);

  Future<WifiScanSnapshot> _scanPhone() async {
    if (!Platform.isAndroid) {
      throw StateError('请手动输入 WiFi 名称');
    }
    final previous = _lastScanAt;
    if (previous != null &&
        DateTime.now().difference(previous).inSeconds < 30) {
      throw StateError('请稍后再搜索，或手动输入 WiFi 名称');
    }
    final permission = await Permission.locationWhenInUse.request();
    if (!mounted) throw StateError('配网页面已关闭');
    if (!permission.isGranted) {
      throw StateError('搜索 WiFi 需要精确位置权限。也可以手动输入网络名称。');
    }
    _lastScanAt = DateTime.now();
    widget.ble.diagnostics?.info('手机 WiFi 扫描', '开始搜索手机附近的 2.4 GHz 网络');
    final result = await _wifiScan.invokeMapMethod<String, dynamic>('scan');
    if (!mounted) throw StateError('配网页面已关闭');
    final values = result?['networks'];
    if (values is! List) throw StateError('手机返回的 WiFi 列表无效');
    final snapshot = WifiScanSnapshot(
      networks: values
          .whereType<Map>()
          .map((v) => Map<String, dynamic>.from(v))
          .toList(),
      cached: result?['cached'] == true,
    );
    _lastSnapshot = snapshot;
    return snapshot;
  }

  Future<void> _selectNetwork() async {
    if (_busy || _pickerOpen) return;
    _pickerOpen = true;
    FocusScope.of(context).unfocus();
    try {
      final ssid = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => WifiNetworkPicker(
          scan: _scan,
          selectedSsid: _ssid.text,
          initialSnapshot: _lastSnapshot,
        ),
      );
      if (!mounted || _linkChanged || ssid == null) return;
      setState(() {
        if (_ssid.text != ssid) _password.clear();
        _ssid.text = ssid;
        _error = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_linkChanged) _passwordFocus.requestFocus();
      });
    } finally {
      _pickerOpen = false;
    }
  }

  Future<void> _configure() => _run(() async {
        setState(() {
          _bindingNotice = null;
          _bindingFailed = false;
          _bindingActive = false;
          _nasMqttReady = false;
        });
        final ssid = _ssid.text;
        final password = _password.text;
        if (!isValidWifiSsid(ssid) || !isValidWifiPassword(password)) {
          throw StateError(
              'SSID 需为 1–32 个 UTF-8 字节；密码需为 8–63 位 ASCII 或 64 位十六进制');
        }
        FocusScope.of(context).unfocus();
        setState(() {
          _state = 'connecting';
          _hidePassword = true;
        });
        final start = await _request('wifi.configure',
            requestId: _requestId(),
            payload: {'ssid': ssid, 'password': password});
        _checkFailure(start);
        for (var i = 0; i < 90; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          if (!mounted) return;
          final status = await _request('wifi.status');
          if (!mounted) return;
          final current = status['state']?.toString() ?? '';
          if (current == 'connected') {
            setState(() {
              _state = current;
              _ip = status['ip']?.toString();
              _connectedSsid = status['ssid']?.toString();
              _password.clear();
              _ssid.clear();
            });
            if (widget.networkOnly) {
              Navigator.pop(context, false);
              return;
            }
            await _bindAfterProvisioning(status);
            return;
          }
          _checkFailure(status);
        }
        throw StateError('连接结果待确认，请刷新设备状态');
      });

  void _checkFailure(Map<String, dynamic> status) {
    final state = status['state'];
    if (state != 'failed' && state != 'interrupted') return;
    setState(() => _state = state as String);
    throw StateError(status['error']?.toString() ?? '请检查网络后重试');
  }

  Future<WifiBinding?> _activeBinding(String? deviceId) async {
    if (deviceId == null || deviceId.isEmpty) return null;
    try {
      final records = await WifiBindingStore().load();
      for (final binding in records) {
        if (binding.deviceId == deviceId && binding.state == 'active') {
          return binding;
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<bool> _checkNasMqttState(WifiBinding binding) async {
    final gateway = NasGatewayTransport();
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    try {
      while (mounted && !_linkChanged && DateTime.now().isBefore(deadline)) {
        if (!mounted) return false;
        final result = await gateway.tryReadState(binding);
        if (!mounted || _linkChanged) return false;
        final body = result?.body;
        if (result?.statusCode == 200 &&
            body?['deviceId'] == binding.deviceId &&
            // P2：Gateway 返回手机实例标识 appInstanceId。
            body?['appInstanceId'] == binding.tokenId &&
            body?['bindingState'] == 'active' &&
            body?['stale'] == false &&
            body?['stateFreshness'] == 'fresh') {
          final fanRunning = body?['fan'] == true;
          if (mounted) {
            setState(() {
              _nasMqttReady = true;
              _bindingNotice = '已连接网关，风机${fanRunning ? '运行中' : '已停止'}。';
            });
            TopToast.show(context, '已同步设备状态');
          }
          return true;
        }
        if (DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 1500));
        }
      }
      if (mounted) {
        setState(() {
          _nasMqttReady = false;
          _bindingNotice = '手机已绑定，网关还没收到设备状态。请检查网关设置后重试。';
        });
      }
      return false;
    } finally {
      gateway.dispose();
    }
  }

  /// 配网只负责让设备联网；NAS MQTT 控制还需要本机授权绑定。
  /// 配网成功后自动完成一次绑定，避免出现“WiFi 已连接但 App 没有绑定”。
  Future<bool> _bindAfterProvisioning(Map<String, dynamic> status) async {
    final deviceId = status['deviceId']?.toString();
    if (status['state'] != 'connected') {
      setState(() => _state = status['state']?.toString() ?? 'unknown');
      throw StateError('请先连接 WiFi');
    }
    final existingBinding = await _activeBinding(deviceId);
    if (!mounted || _linkChanged) return false;
    if (existingBinding != null) {
      if (mounted) {
        setState(() {
          _bindingNotice = '手机已绑定，正在检查网关…';
          _bindingFailed = false;
          _bindingActive = true;
          _nasMqttReady = false;
        });
      }
      await _checkNasMqttState(existingBinding);
      return true;
    }
    String? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (!mounted || _linkChanged) return false;
      final controller = WifiBindingController(widget.ble);
      try {
        await controller.bind();
        if (controller.error == null &&
            controller.selected?.state == 'active') {
          final binding = controller.selected!;
          if (mounted) {
            setState(() {
              _bindingNotice = '手机已绑定，正在检查网关…';
              _bindingFailed = false;
              _bindingActive = true;
              _nasMqttReady = false;
            });
          }
          await _checkNasMqttState(binding);
          return true;
        }
        lastError = controller.error;
      } catch (error) {
        lastError = error.toString();
      } finally {
        controller.dispose();
      }
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    if (mounted) {
      setState(() {
        _bindingNotice = '手机绑定失败，${lastError ?? '未知错误'}';
        _bindingFailed = true;
        _bindingActive = false;
        _nasMqttReady = false;
      });
    }
    return false;
  }

  Future<void> _openBindingManager() async {
    final switchToMqtt = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => WifiBindingAndNasPage(ble: widget.ble)),
    );
    if (!mounted) return;
    if (switchToMqtt == true) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _bindingNotice = null;
      _bindingFailed = false;
      _bindingActive = false;
      _nasMqttReady = false;
    });
    await _refresh();
  }

  Future<void> _refresh() => _run(() async {
        setState(() => _state = 'loading');
        final result = await _request('wifi.status');
        if (!mounted || _linkChanged) return;
        final state = result['state']?.toString() ?? 'unknown';
        // 仅联网入口不读取手机授权，已有的本机记录也不代表网关在线。
        final binding = !widget.networkOnly && state == 'connected'
            ? await _activeBinding(result['deviceId']?.toString())
            : null;
        if (!mounted || _linkChanged) return;
        setState(() {
          _state = state;
          _ip = result['ip']?.toString();
          _connectedSsid = result['ssid']?.toString();
          _error = result['error']?.toString();
          _bindingNotice = binding == null ? null : '这部手机已有绑定记录。';
          _bindingActive = binding != null;
          _bindingFailed = _nasMqttReady = false;
        });
      });

  @override
  void dispose() {
    widget.ble.removeListener(_checkLink);
    _ssid.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _continueBinding() => _run(() async {
        final status = await _request('wifi.status');
        if (!mounted || _linkChanged) return;
        if (_bindingActive && status['state'] == 'connected') {
          // 检查网关只读，授权已丢失时由用户决定是否重新绑定。
          final binding = await _activeBinding(status['deviceId']?.toString());
          if (!mounted || _linkChanged) return;
          if (binding == null) {
            setState(() {
              _bindingActive = false;
              _bindingNotice = '未找到有效授权，请重新绑定。';
            });
            return;
          }
          setState(() => _bindingNotice = '正在检查网关…');
          await _checkNasMqttState(binding);
          return;
        }
        await _bindAfterProvisioning(status);
      });

  String _errorMessage(String error) => switch (error.toUpperCase()) {
        'AUTH_FAILED' || 'WRONG_PASSWORD' => '请核对 WiFi 密码后重试。',
        'NO_AP_FOUND' => '找不到这个网络，请确认路由器已开启 2.4 GHz WiFi。',
        _ => error,
      };

  @override
  Widget build(BuildContext context) {
    final connected = _state == 'connected';
    final selected = _ssid.text.isNotEmpty;
    final invalid =
        _password.text.isNotEmpty && !isValidWifiPassword(_password.text);
    final title = switch (_state) {
      'loading' => '正在读取网络状态…',
      'unconfigured' => '设备还没有连接 WiFi',
      'connected' =>
        _connectedSsid?.isNotEmpty == true ? _connectedSsid! : 'WiFi 已连接',
      'connecting' => '正在连接 WiFi…',
      'failed' => 'WiFi 连接失败',
      'interrupted' => '连接已中断',
      'disconnected' => 'WiFi 已断开',
      _ => '暂时无法确认网络状态',
    };
    return Scaffold(
        appBar: AppBar(title: Text(connected ? '设备网络' : '连接 WiFi'), actions: [
          if (!_linkChanged)
            IconButton(
                tooltip: '刷新网络状态',
                onPressed: _busy ? null : _refresh,
                icon: const Icon(Icons.refresh_rounded)),
        ]),
        body: SafeArea(
            child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                children: [
              if (_linkChanged) ...[
                const Text('蓝牙连接已变化，请返回后重新连接设备。'),
                const SizedBox(height: 20),
                FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('返回')),
              ] else ...[
                Text(title, style: Theme.of(context).textTheme.titleLarge),
                if (connected) ...[
                  const SizedBox(height: 6),
                  Text(_ip?.isNotEmpty == true ? '已连接 · $_ip' : '设备已联网'),
                ],
                if (_busy)
                  const Padding(
                      padding: EdgeInsets.only(top: 16),
                      child: LinearProgressIndicator()),
                if (_error?.isNotEmpty == true)
                  Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(_errorMessage(_error!),
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error))),
                if (connected) ...[
                  const SizedBox(height: 16),
                  if (widget.networkOnly)
                    FilledButton(
                        onPressed:
                            _busy ? null : () => Navigator.pop(context, false),
                        child: const Text('使用当前网络'))
                  else ...[
                    if (_bindingNotice != null)
                      Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(_bindingNotice!,
                              style: TextStyle(
                                  color: _bindingFailed
                                      ? Theme.of(context).colorScheme.error
                                      : null))),
                    if (!_nasMqttReady)
                      FilledButton(
                          onPressed: _busy ? null : _continueBinding,
                          child: Text(_bindingActive
                              ? '检查网关连接'
                              : _bindingFailed
                                  ? '重试绑定'
                                  : '绑定这部手机')),
                    TextButton(
                        onPressed: _busy ? null : _openBindingManager,
                        child: const Text('管理绑定与网关')),
                  ],
                ],
                if (_state != 'loading' &&
                    !(_busy && _state == 'connecting')) ...[
                  const Divider(height: 40),
                  ListTile(
                      contentPadding: EdgeInsets.zero,
                      enabled: !_busy,
                      leading: const Icon(Icons.wifi_rounded),
                      title: Text(selected
                          ? _ssid.text
                          : connected
                              ? '更换 WiFi'
                              : '选择 WiFi 网络'),
                      subtitle:
                          Text(selected ? '点按更换网络' : '搜索 2.4 GHz 网络或手动输入'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _busy ? null : _selectNetwork),
                  if (selected) ...[
                    const SizedBox(height: 14),
                    TextField(
                        controller: _password,
                        focusNode: _passwordFocus,
                        enabled: !_busy,
                        onChanged: (_) => setState(() {}),
                        obscureText: _hidePassword,
                        autocorrect: false,
                        enableSuggestions: false,
                        onSubmitted: (_) {
                          if (!invalid && _password.text.isNotEmpty) {
                            unawaited(_configure());
                          }
                        },
                        decoration: InputDecoration(
                            labelText: 'WiFi 密码',
                            helperMaxLines: 3,
                            helperText: invalid
                                ? '请输入 8–63 位英文、数字或符号，或 64 位十六进制密钥。'
                                : null,
                            suffixIcon: IconButton(
                                tooltip: _hidePassword ? '显示密码' : '隐藏密码',
                                onPressed: () => setState(
                                    () => _hidePassword = !_hidePassword),
                                icon: Icon(_hidePassword
                                    ? Icons.visibility
                                    : Icons.visibility_off)))),
                    const SizedBox(height: 18),
                    FilledButton(
                        onPressed: _busy || invalid || _password.text.isEmpty
                            ? null
                            : _configure,
                        child: const Text('连接此网络')),
                    const SizedBox(height: 12),
                    const Text('如果手机弹出蓝牙配对请求，请确认配对。'),
                  ],
                ],
              ],
            ])));
  }
}
