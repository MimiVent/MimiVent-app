import 'dart:async';
import '../../data/mimivent_controller.dart';
import 'package:flutter/material.dart';
import 'member_invitation.dart';
import '../control/device_status_presenter.dart';
import 'nas_gateway_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:math';

import '../../shared/widgets/app_tiles.dart';
import '../../shared/widgets/top_toast.dart';
import '../../ble/mimivent_ble_manager.dart';
import 'nas_setup_config.dart';
import 'nas_setup_qr_scanner_page.dart';
import 'device_gateway_state.dart';
import 'gateway_setup_flow.dart';
import 'gateway_overview.dart';
import 'gateway_settings.dart';
import 'gateway_setup_guide.dart';
import 'wifi_binding_controller.dart';
import 'wifi_binding.dart';

class WifiBindingAndNasPage extends StatefulWidget {
  const WifiBindingAndNasPage(
      {required this.ble,
      this.onOpenWifiProvisioning,
      this.onConnectForWifi,
      this.initialBinding,
      this.liveController,
      this.scanOnOpen = false,
      this.joinOnOpen = false,
      this.onSwitchToNasMqtt,
      super.key});
  final MimiVentBleManager ble;
  final VoidCallback? onOpenWifiProvisioning;
  final VoidCallback? onConnectForWifi;

  /// 从 MQTT 通道进入时已知的有效绑定；蓝牙未连接也能选中正确记录。
  final WifiBinding? initialBinding;
  final MimiVentController? liveController;
  final bool scanOnOpen;
  final bool joinOnOpen;

  /// 加入已有服务成功后，直接请求首页完成 MQTT 通道切换。
  /// 未提供时继续通过路由结果向上回传，兼容嵌套设置入口。
  final Future<void> Function()? onSwitchToNasMqtt;
  @override
  State<WifiBindingAndNasPage> createState() => _WifiBindingAndNasPageState();
}

class _WifiBindingAndNasPageState extends State<WifiBindingAndNasPage>
    with WidgetsBindingObserver {
  late final WifiBindingController controller;
  Map<String, dynamic>? mqttStatus;
  int _bleSession = 0;
  String? _bleId;

  bool _initialized = false;
  bool _refreshPending = false;
  int? _refreshSession;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        ModalRoute.of(context)?.isCurrent == true) {
      _scheduleRefresh();
    }
  }

  void _scheduleRefresh() {
    if (!_initialized || _refreshPending || _refreshSession == _bleSession) {
      return;
    }
    _refreshPending = true;
    scheduleMicrotask(_flushRefresh);
  }

  void _flushRefresh() {
    if (!mounted ||
        !_refreshPending ||
        _refreshSession == _bleSession ||
        controller.busy ||
        widget.ble.isOtaExclusive) return;
    _refreshPending = false;
    unawaited(_refreshConnection());
  }

  void _bleChanged() {
    final id = widget.ble.isConnected ? widget.ble.connectedDeviceId : null;
    if (id != _bleId) {
      _bleId = id;
      _pendingSetup.connectedTo(id);
      _bleSession++;
      _invalidateGatewayAccess();
      _nasMqttStateReady = false;
      _refreshPending = false;
      if (id != null) _scheduleRefresh();
      mqttStatus = null;
    }
    changed();
  }

  Map<String, String>? gatewayConfig;
  final _pendingSetup = PendingGatewaySetup();
  NasSetupConfig? get _pendingNasSetupConfig => _pendingSetup.config;
  bool _nasMqttStateReady = false;
  bool _managingApps = false;
  bool _gatewayAccessChecking = false;
  bool _gatewayAccessValid = false;
  bool _gatewayAccessRejected = false;
  String? _gatewayAccessDeviceId;
  String? _gatewayAccessTokenId;
  String? _gatewayAccessMessage;
  int _gatewayAccessGeneration = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    controller =
        WifiBindingController(widget.ble, sessionVersion: () => _bleSession);
    controller.addListener(changed);
    _bleId = widget.ble.isConnected ? widget.ble.connectedDeviceId : null;
    widget.ble.addListener(_bleChanged);
    controller.load(selectFirst: !widget.ble.isConnected).then((_) async {
      if (!mounted) return;
      _initialized = true;
      final session = _bleSession;
      await _refreshConnection(initial: true);
      if (mounted &&
          widget.scanOnOpen &&
          session == _bleSession &&
          widget.ble.isConnected &&
          !widget.ble.isOtaExclusive &&
          ModalRoute.of(context)?.isCurrent == true) {
        await importNasSetupQr();
      } else if (mounted &&
          widget.joinOnOpen &&
          session == _bleSession &&
          !controller.busy &&
          ModalRoute.of(context)?.isCurrent == true) {
        await joinWithCode();
      }
    });
    controller.gatewayTransport.loadConfig().then((value) {
      if (!mounted) return;
      setState(() => gatewayConfig = value);
    });
  }

  Future<void> _refreshConnection({bool initial = false}) async {
    if (widget.ble.isOtaExclusive) {
      _refreshPending = true;
      return;
    }
    final session = _bleSession;
    if (_refreshSession == session) return;
    _refreshSession = session;
    bool interrupted() {
      if (!mounted || session != _bleSession) return true;
      if (!widget.ble.isOtaExclusive) return false;
      _refreshPending = true;
      return true;
    }

    try {
      final known = initial ? widget.initialBinding : null;
      if (known != null && known.state == 'active') {
        controller.select(known);
      } else if (widget.ble.isConnected) {
        await controller.run(() async {
          Map<String, dynamic>? current;
          try {
            current = await controller.request('wifi.mqtt.status');
          } catch (_) {
            // 读取失败时清除上次的在线标记，仍可核对本机授权。
          }
          if (interrupted()) return;
          setState(() => mqttStatus = current);
          await controller.syncSelectedWithDevice(sessionChanged: interrupted);
        }, clearData: false);
        if (interrupted()) return;
      }
      await _refreshGatewayAccess();
    } finally {
      // 旧会话晚到的回包不能清除新一轮刷新标记。
      if (_refreshSession == session) _refreshSession = null;
      if (mounted && _refreshPending) scheduleMicrotask(_flushRefresh);
    }
  }

  void changed() {
    if (!mounted) return;
    if (_refreshPending && !controller.busy && !widget.ble.isOtaExclusive) {
      scheduleMicrotask(_flushRefresh);
    }
    setState(() {});
  }

  /// dialog 关闭后还有退场动画，立即 dispose 控制器会让仍在构建的 widget
  /// 访问已释放对象，触发 framework 的 _dependents.isEmpty 断言。
  void _disposeLater(Iterable<TextEditingController> controllers) {
    final pending = controllers.toList(growable: false);
    Future<void>.delayed(const Duration(seconds: 1), () {
      for (final item in pending) {
        item.dispose();
      }
    });
  }

  String _pendingAgeLabel(int? ageMs, bool estimated) {
    if (ageMs == null) return '等待时长未知';
    final prefix = estimated ? '至少已等待' : '已等待';
    if (ageMs < 60000) return '$prefix ${ageMs ~/ 1000} 秒';
    return '$prefix ${ageMs ~/ 60000} 分 ${(ageMs % 60000) ~/ 1000} 秒';
  }

  String _stateAgeLabel(dynamic value) {
    final ageMs = value is num ? value.toDouble() : double.tryParse('$value');
    if (ageMs == null || !ageMs.isFinite || ageMs < 0) return '未知';
    if (ageMs < 1000) return '${ageMs.round()} ms 前';
    return '${(ageMs / 1000).toStringAsFixed(1)} 秒前';
  }

  bool get _gatewayAccessMatchesSelection {
    final binding = controller.selected;
    return binding != null &&
        _gatewayAccessDeviceId == binding.deviceId &&
        _gatewayAccessTokenId == binding.tokenId;
  }

  Future<void> _refreshGatewayAccess({
    WifiBinding? binding,
  }) async {
    final target = binding ?? controller.selected;
    final generation = ++_gatewayAccessGeneration;
    if (target == null || target.state != 'active') {
      if (!mounted) return;
      setState(() {
        _gatewayAccessChecking = false;
        _gatewayAccessValid = false;
        _gatewayAccessRejected = false;
        _gatewayAccessDeviceId = target?.deviceId;
        _gatewayAccessTokenId = target?.tokenId;
        _gatewayAccessMessage = '需要先完成设备服务授权';
      });
      return;
    }
    if (mounted) {
      setState(() {
        _gatewayAccessChecking = true;
        _gatewayAccessValid = false;
        _gatewayAccessRejected = false;
        _gatewayAccessDeviceId = target.deviceId;
        _gatewayAccessTokenId = target.tokenId;
        _gatewayAccessMessage = null;
      });
    }
    bool current() => mounted && generation == _gatewayAccessGeneration;
    final access = await controller.gatewayTransport
        .checkAccess(target, isCurrent: current);
    if (!current()) return;
    final valid = access == GatewayAccess.verified;
    final rejected = access == GatewayAccess.rejected;
    setState(() {
      _gatewayAccessChecking = false;
      _gatewayAccessValid = valid;
      _gatewayAccessRejected = rejected;
      _gatewayAccessMessage = valid
          ? '网关授权已验证'
          : rejected
              ? '此手机的网关授权已清除或失效，请先重新加入/绑定'
              : '暂时无法验证网关授权，可检查网关后重试';
    });
  }

  Future<void> _verifyNasState(WifiBinding binding) async {
    final generation = ++_gatewayAccessGeneration;
    setState(() => _gatewayAccessChecking = true);
    NasGatewayHttpResult? result;
    try {
      result = await controller.gatewayTransport.tryReadState(binding);
    } catch (_) {
      // 地址损坏等初始化异常也走未取得状态分支，让用户可以重试。
    }
    if (!mounted || generation != _gatewayAccessGeneration) return;
    final valid = freshGatewayState(result?.statusCode, result?.body,
        deviceId: binding.deviceId, tokenId: binding.tokenId);
    final rejected = result?.statusCode == 401 || result?.statusCode == 403;
    Map<String, dynamic>? refreshedMqttStatus;
    if (valid && widget.ble.isConnected && !widget.ble.isOtaExclusive) {
      try {
        refreshedMqttStatus = await controller.request('wifi.mqtt.status');
      } catch (_) {
        // 网关读取已成功，BLE 状态可在下次连接时刷新。
      }
      if (!mounted || generation != _gatewayAccessGeneration) return;
    }
    setState(() {
      _gatewayAccessChecking = false;
      _gatewayAccessDeviceId = binding.deviceId;
      _gatewayAccessTokenId = binding.tokenId;
      if (refreshedMqttStatus != null) mqttStatus = refreshedMqttStatus;
      if (valid) {
        _gatewayAccessValid = true;
        _gatewayAccessRejected = false;
        _gatewayAccessMessage = '网关授权和设备状态均可用';
        controller.error = null;
      } else if (rejected) {
        _gatewayAccessValid = false;
        _gatewayAccessRejected = true;
        _gatewayAccessMessage = '此手机的网关授权已清除或失效，请先重新加入/绑定';
      } else {
        _gatewayAccessValid = false;
        _gatewayAccessMessage = '未取得当前设备的实时状态，请检查网关和设备连接';
      }
    });
    if (valid) controller.status = result!.body;
    controller.changed();
    TopToast.show(
      context,
      valid
          ? '网关已连接，设备状态已读取'
          : rejected
              ? '网关拒绝此手机：授权无效'
              : '暂未取得当前设备的实时状态',
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.removeListener(changed);
    widget.ble.removeListener(_bleChanged);
    controller.dispose();
    super.dispose();
  }

  Future<void> _changeWifi() async {
    if (widget.ble.isConnected) {
      widget.onOpenWifiProvisioning?.call();
      return;
    }
    final route = ModalRoute.of(context);
    if (widget.onConnectForWifi == null || route == null) {
      TopToast.show(context, '请先回到首页连接设备蓝牙');
      return;
    }
    final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('更换 Wi-Fi 需要蓝牙'),
                content:
                    const Text('请靠近要配网的设备。蓝牙连接成功后将打开 Wi-Fi 设置，取消不会更改当前配置。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('连接蓝牙并继续')),
                ]));
    if (!mounted || proceed != true || !route.isCurrent) return;
    final connect = widget.onConnectForWifi!;
    Navigator.pop(context, false);
    await route.completed;
    connect();
  }

  Future<bool> confirm(String title, String text,
          {String confirmLabel = '确认'}) async =>
      await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                  scrollable: true,
                  title: Text(title),
                  content: Text(text),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(confirmLabel))
                  ])) ??
      false;
  Future<void> manageClients() async {
    final binding = controller.selected;
    if (binding == null) {
      TopToast.show(context, '请先选择已绑定的设备');
      return;
    }
    setState(() => _managingApps = true);
    Map<String, dynamic> data;
    try {
      data = await controller.gatewayTransport.listApps(binding);
    } catch (error) {
      if (mounted) TopToast.show(context, '$error');
      return;
    } finally {
      if (mounted) setState(() => _managingApps = false);
    }
    if (!mounted || controller.selected != binding) return;
    final clients = (data['apps'] as List).cast<Map<String, dynamic>>();
    String clientName(Map<String, dynamic> client) {
      final name = (client['name'] as String).trim();
      return name.isEmpty ? '未命名手机' : name;
    }

    final currentAppId = data['currentAppInstanceId'] as String;
    final dialogHeight = min(440.0, max(120.0, clients.length * 72.0));
    final target = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('已授权手机'),
        content: SizedBox(
          width: double.maxFinite,
          height: dialogHeight,
          child: clients.isEmpty
              ? const Center(child: Text('还没有已授权手机'))
              : ListView.builder(
                  itemCount: clients.length,
                  itemBuilder: (context, index) {
                    final client = clients[index];
                    final appId = client['appInstanceId'] as String;
                    final isCurrent = appId == currentAppId;
                    final revoked = client['revoked'] == true;
                    return AppListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(isCurrent ? '这部手机' : clientName(client)),
                      subtitle: Text([
                        if (isCurrent)
                          clientName(client)
                        else if (revoked)
                          '已撤销'
                        else
                          '已授权',
                        appId.substring(0, 8),
                      ].join(' · ')),
                      trailing: !isCurrent && !revoked
                          ? IconButton(
                              tooltip: '撤销此手机',
                              icon: const Icon(Icons.person_remove_outlined),
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(appId),
                            )
                          : null,
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (!mounted || target == null || controller.selected != binding) return;
    final name = clientName(
        clients.firstWhere((item) => item['appInstanceId'] == target));
    if (!await confirm('撤销手机授权？',
            '「$name」(${target.substring(0, 8)}) 将无法再通过网关控制设备 ${binding.deviceId.substring(0, 8)}。其他手机不受影响。',
            confirmLabel: '撤销授权') ||
        !mounted ||
        controller.selected != binding) return;
    setState(() => _managingApps = true);
    try {
      await controller.gatewayTransport.revokeApp(binding, target);
      if (mounted) TopToast.show(context, '已撤销「$name」的网关权限');
    } catch (error) {
      if (mounted) TopToast.show(context, '$error');
    } finally {
      if (mounted) setState(() => _managingApps = false);
    }
  }

  Future<void> configureNasGateway() async {
    final config = await controller.gatewayTransport.loadConfig();
    if (!mounted) return;
    final url = TextEditingController(text: config['url']);
    final pin = TextEditingController(text: config['certificatePin']);
    final bulk = TextEditingController();
    var enabled = config['enabled'] == 'true';
    String? bulkError;
    // 支持两类输入：部署脚本生成的 mimivent:// 连接串，或 .env 的 KEY=VALUE。
    // MQTT 密码不应复制进这个表单；成功导入后立即清除粘贴文本。
    void applyBulk(String raw, StateSetter setDialogState) {
      final text = raw.trim();
      void fail(String message) {
        bulk.clear();
        setDialogState(() => bulkError = message);
      }

      if (text.isEmpty) {
        fail('请先粘贴 NAS 连接串或配置项');
        return;
      }
      String? host;
      String gwPort = '8444';
      String? certPin;
      final isConnectionUri = text.startsWith('mimivent://');
      if (isConnectionUri) {
        final uri = Uri.tryParse(text);
        if (uri == null ||
            uri.scheme != 'mimivent' ||
            uri.host != 'nas' ||
            uri.hasFragment ||
            uri.userInfo.isNotEmpty) {
          fail('连接串格式无效，请从 NAS 部署输出重新复制');
          return;
        }
        final q = uri.queryParameters;
        host = q['host'];
        gwPort = q['gwPort'] ?? gwPort;
        certPin = q['pin'] ?? q['certPinSha256'];
      } else {
        final map = <String, String>{};
        for (final line in text.split(RegExp(r'[\r\n]+'))) {
          final trimmed = line.trim();
          if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
          final i = trimmed.indexOf('=');
          if (i > 0) {
            final key = trimmed.substring(0, i).trim();
            if (const {
              'NAS_IP',
              'host',
              'MIMIVENT_NAS_HOST',
              'NAS_GW_PORT',
              'gwPort',
              'NAS_CERT_SHA256',
              'pin',
              'certPinSha256',
            }.contains(key)) {
              map[key] = trimmed
                  .substring(i + 1)
                  .trim()
                  .replaceAll(RegExp(r'''^['"]|['"]$'''), '');
            }
          }
        }
        host = map['NAS_IP'] ?? map['host'] ?? map['MIMIVENT_NAS_HOST'];
        gwPort = map['NAS_GW_PORT'] ?? map['gwPort'] ?? gwPort;
        certPin = map['NAS_CERT_SHA256'] ?? map['pin'] ?? map['certPinSha256'];
      }
      final hostPattern = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9.\-]{0,252}$');
      final port = int.tryParse(gwPort);
      final normalizedPin = certPin?.toLowerCase();
      if (host == null || !hostPattern.hasMatch(host)) {
        fail('缺少有效 NAS_IP；请粘贴 NAS 输出的连接串或对应配置项');
        return;
      }
      if (port == null || port < 1 || port > 65535) {
        fail('网关端口须为 1–65535 的数字');
        return;
      }
      if (normalizedPin != null &&
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(normalizedPin)) {
        fail('证书指纹无效，应为 64 位 SHA-256 十六进制值');
        return;
      }
      if (isConnectionUri && normalizedPin == null) {
        fail('连接串中缺少 pin 证书指纹');
        return;
      }
      url.text = 'https://$host:$port';
      if (normalizedPin != null) {
        pin.text = normalizedPin;
      } else {
        pin.clear();
      }
      bulk.clear();
      setDialogState(() => bulkError = null);
    }

    final save = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('网关地址与证书'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: bulk,
                maxLines: 3,
                minLines: 1,
                decoration: const InputDecoration(
                  labelText: '粘贴网关配置（推荐）',
                  hintText:
                      'mimivent://nas?host=192.168.1.20&gwPort=8444&pin=<64位指纹>',
                  helperText:
                      '支持 mimivent://nas 或 mimivent://remote 配置串；请勿粘贴含密码的完整 .env。',
                ),
                autocorrect: false,
                textCapitalization: TextCapitalization.none,
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => applyBulk(bulk.text, setDialogState),
                  icon: const Icon(Icons.input),
                  label: const Text('导入并填入'),
                ),
              ),
              if (bulkError != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(bulkError!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ),
              const SizedBox(height: 8),
              TextField(
                controller: url,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'HTTPS 地址',
                  hintText: 'https://NAS局域网IP:8444',
                  helperText: '使用 NAS 局域网 IPv4，不要填远程访问网址。',
                ),
                autocorrect: false,
                textCapitalization: TextCapitalization.none,
              ),
              TextField(
                controller: pin,
                maxLength: 64,
                decoration: const InputDecoration(
                  labelText: '证书 SHA-256 指纹',
                  helperText: '见下方配置说明中的高级参数',
                ),
                autocorrect: false,
                textCapitalization: TextCapitalization.none,
              ),
              AppSwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('启用 网关控制'),
                subtitle: const Text('网关不可达时会提示切换蓝牙，不会自动改走设备直连'),
                value: enabled,
                onChanged: (value) => setDialogState(() => enabled = value),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => showNasSetupGuide(context),
                  icon: const Icon(Icons.help_outline),
                  label: const Text('不知道地址或证书指纹？查看配置说明'),
                ),
              ),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (save == true) {
      try {
        await controller.gatewayTransport.saveConfig(
          url: url.text,
          certificatePin: pin.text,
          enabled: enabled,
        );
        gatewayConfig = await controller.gatewayTransport.loadConfig();
        if (mounted) {
          _pendingSetup.clear();
          controller.status = null;
          unawaited(_refreshGatewayAccess());
          TopToast.show(context, '网关设置已保存');
        }
      } on FormatException catch (error) {
        if (mounted) {
          TopToast.show(context, error.message);
        }
      }
    }
    _disposeLater([url, pin, bulk]);
  }

  /// 本机 App 实例标识（32 hex），与 controller 内部使用同一存储键。
  Future<String> localAppInstanceId() async {
    final preferences = await SharedPreferences.getInstance();
    const key = 'mimivent.gateway.app_instance_id.v1';
    final existing = preferences.getString(key);
    if (existing != null && RegExp(r'^[0-9a-f]{32}$').hasMatch(existing)) {
      return existing;
    }
    final raw = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    final generated =
        raw.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    await preferences.setString(key, generated);
    return generated;
  }

  Future<void> showJoinCode(WifiBinding binding) async {
    if (_managingApps || controller.selected != binding) return;
    setState(() => _managingApps = true);
    try {
      final config = await controller.gatewayTransport.loadConfig();
      if (!mounted || controller.selected != binding) return;
      final url = config['url'] ?? '';
      final pin = config['certificatePin'] ?? '';
      if (url.isEmpty || pin.isEmpty) {
        TopToast.show(context, '请先设置手机端网关');
        return;
      }
      final invite = await controller.gatewayTransport
          .createInvite(binding)
          .timeout(const Duration(seconds: 10));
      if (!mounted || controller.selected != binding) return;
      final code = invite['inviteCode'];
      if (invite['deviceId'] != binding.deviceId ||
          code is! String ||
          !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(code)) {
        TopToast.show(context, '未取得当前设备的邀请，请重试');
        return;
      }
      final expires = invite['expiresAt'];
      await showDialog<void>(
          context: context,
          builder: (_) => MemberInviteDialog(
              invitation: MemberInvitation(url, pin, code, binding.deviceId),
              expiresAt: expires is int
                  ? DateTime.fromMillisecondsSinceEpoch(expires)
                  : null));
    } on NasGatewayException catch (error) {
      if (!mounted || controller.selected != binding) return;
      if (error.code == 'AUTH_REQUIRED' || error.code == 'ADMIN_REQUIRED') {
        setState(() {
          _gatewayAccessValid = false;
          _gatewayAccessRejected = error.code == 'AUTH_REQUIRED';
          _gatewayAccessMessage =
              _gatewayAccessRejected ? '手机授权已失效，请重新加入。' : '请更新网关后再邀请成员。';
        });
      }
      TopToast.show(context, error.message);
    } on TimeoutException {
      if (mounted) TopToast.show(context, '网关未响应，请稍后重试');
    } catch (_) {
      if (mounted) TopToast.show(context, '未能生成邀请，请检查网关连接');
    } finally {
      if (mounted) setState(() => _managingApps = false);
    }
  }

  Future<void> joinWithCode() async {
    if (_managingApps) return;
    final result = await showDialog<(MemberInvitation, String)>(
        context: context,
        builder: (_) => MemberJoinDialog(
            scan: (dialogContext) => Navigator.of(dialogContext).push<String>(
                MaterialPageRoute(
                    builder: (_) =>
                        const NasSetupQrScannerPage(rawMode: true)))));
    if (!mounted || result == null || _managingApps) return;
    final (invite, name) = result;
    final deviceId = invite.deviceId;
    setState(() => _managingApps = true);
    try {
      final transport = controller.gatewayTransport;
      final current = await transport.loadConfig();
      if (!mounted) return;
      if ((current['url'] ?? '').isNotEmpty &&
          (current['url'] != invite.url ||
              current['certificatePin'] != invite.pin)) {
        if (!await confirm('切换手机端网关？', '加入后将使用 ${invite.url}，原网关下的设备可能暂时无法控制。',
                confirmLabel: '切换并加入') ||
            !mounted) return;
      }
      final appInstanceId = await localAppInstanceId();
      if (!mounted) return;
      final binding = await transport.redeemInvite(
          inviteCode: invite.code,
          appInstanceId: appInstanceId,
          name: name.isEmpty ? '手机' : name,
          url: invite.url,
          certificatePin: invite.pin,
          deviceId: deviceId);
      if (!mounted) return;
      await controller.persist([
        ...controller.records.where((r) => r.deviceId != deviceId),
        binding,
      ]);
      if (!mounted) return;
      await transport.saveConfig(
          url: invite.url, certificatePin: invite.pin, enabled: true);
      if (!mounted) return;
      _pendingSetup.clear();
      _invalidateGatewayAccess();
      gatewayConfig = await transport.loadConfig();
      if (!mounted) return;
      controller.select(binding);
      if (mounted) {
        setState(() {});
        // 加入只是取得本机访问凭据；必须再经过首页的网关状态、设备 MQTT
        // 与租约检查，确认可用后才切换控制通道。
        final switchToNasMqtt = widget.onSwitchToNasMqtt;
        if (switchToNasMqtt != null) {
          await switchToNasMqtt();
        } else if (mounted) {
          // 嵌套设置入口由外层路由把意图传回首页。
          Navigator.of(context).pop(true);
        }
      }
    } on NasGatewayException catch (error) {
      if (mounted) {
        TopToast.show(
            context,
            switch (error.code) {
              'INVITE_INVALID_OR_EXPIRED' => '邀请已失效或已使用，请让对方重新生成。',
              'APP_LIMIT_REACHED' => '已达到手机数量上限，请先移除不用的手机。',
              _ => error.message,
            });
      }
    } catch (_) {
      if (mounted) TopToast.show(context, '加入未完成，请检查本机绑定记录和网关设置。');
    } finally {
      if (mounted) setState(() => _managingApps = false);
    }
  }

  Future<void> importNasSetupQr() async {
    final scanSession = _bleSession;
    final config = await Navigator.of(context).push<NasSetupConfig>(
      MaterialPageRoute(builder: (_) => const NasSetupQrScannerPage()),
    );
    if (!mounted || config == null) return;
    if (scanSession != _bleSession) {
      TopToast.show(context, '扫码期间蓝牙连接已变化，请核对设备后重新扫码');
      return;
    }
    final session = _bleSession;
    final canConfigureDevice = widget.ble.isConnected;
    final accepted = await confirm(
      canConfigureDevice
          ? (config.serviceType == 'remote' ? '导入远程服务配置' : '导入 NAS 配置')
          : (config.serviceType == 'remote' ? '保存远程网关配置' : '保存 网关配置'),
      '${config.serviceType == 'remote' ? '远程网关' : 'NAS'}：${config.host}\nMQTT Broker：${config.mqttHost ?? config.host}:${config.mqttPort}${config.mqttTls ? '（TLS）' : ''}\n网关端口：${config.gatewayPort}\n\n${canConfigureDevice ? '将保存 Gateway 地址，并通过蓝牙配置设备 MQTT、确认或恢复此手机的设备绑定。连接和状态验证完成后可切换 MQTT 控制。密码不会写入本地存储。' : '当前未连接设备蓝牙，将先保存网关地址与证书指纹。接受后 MQTT 配置仅暂存于当前页面内存，连接蓝牙后可直接重试；退出页面即清除。'}',
      confirmLabel: canConfigureDevice ? '导入并配置设备' : '仅保存网关',
    );
    if (!mounted || !accepted) return;
    await _applyGateway(config, session, configureDevice: canConfigureDevice);
  }

  Future<void> applyPendingNasMqttConfig() async {
    final config = _pendingNasSetupConfig;
    if (config == null) return;
    if (!widget.ble.isConnected) {
      TopToast.show(context, '请先连接设备蓝牙，再重试网关配置');
      return;
    }
    await _applyGateway(config, _bleSession,
        configureDevice: true, retry: true);
  }

  Future<void> _applyGateway(NasSetupConfig config, int session,
      {required bool configureDevice, bool retry = false}) async {
    if (controller.busy) return;
    bool sameSession() =>
        mounted && session == _bleSession && widget.ble.isConnected;
    _nasMqttStateReady = false;
    final target = _bleId;
    await controller.run(
        () => runGatewaySetup(
              config: config,
              configureDevice: configureDevice,
              sameSession: sameSession,
              readStatus: () => controller.request('wifi.mqtt.status'),
              saveGateway: () async {
                if (retry) {
                  final saved = await controller.gatewayTransport.loadConfig();
                  if (saved['url'] != config.gatewayUrl ||
                      saved['certificatePin'] != config.certificatePin ||
                      saved['enabled'] != 'true') {
                    throw StateError('网关设置已变化，请重新导入配置码');
                  }
                  return;
                }
                await controller.gatewayTransport.saveConfig(
                  url: config.gatewayUrl,
                  certificatePin: config.certificatePin,
                  enabled: true,
                );
                _pendingSetup.remember(config, target);
                _pendingSetup.connectedTo(_bleId);
                _invalidateGatewayAccess();
                gatewayConfig = await controller.gatewayTransport.loadConfig();
              },
              configure: () async {
                await controller.request('wifi.mqtt.configure', extra: {
                  'payload': {
                    'host': config.mqttHost ?? config.host,
                    'port': config.mqttPort,
                    'username': config.mqttUsername,
                    'password': config.mqttPassword,
                  }
                });
                if (!sameSession()) throw StateError('蓝牙连接已变化，请重新核对设备状态');
                final current = await _waitForMqttConnection(
                    expectedTransport: config.serviceType);
                if (!sameSession() || !mqttSetupReady(current)) return;
                final binding = await _ensureCurrentPhoneBinding(config);
                if (!sameSession()) return;
                _pendingSetup.clear();
                _nasMqttStateReady = await _waitForFreshNasState(binding);
              },
            ),
        clearData: false);
    if (!mounted) return;
    if (controller.error != null) {
      TopToast.show(context, controller.error!);
    } else if (!configureDevice) {
      TopToast.show(context, '网关已保存。配置码暂存于本页，连接蓝牙后可继续。');
    } else if (!sameSession()) {
      TopToast.show(context, '蓝牙连接已变化，请重新核对设备状态');
    } else if (_nasMqttStateReady) {
      await _showNasMqttReadyPrompt();
    } else {
      TopToast.show(
          context,
          _pendingNasSetupConfig != null
              ? '尚未确认新连接，已暂存配置码。请检查设备连接后重试。'
              : '网关尚未收到实时状态，稍后重新验证即可。');
    }
  }

  Future<WifiBinding> _ensureCurrentPhoneBinding(
      [NasSetupConfig? config]) async {
    final network = await controller.request('wifi.status');
    final deviceId = network['deviceId']?.toString();
    if (deviceId == null || deviceId.isEmpty) {
      throw StateError('设备未返回身份，无法确认手机绑定');
    }
    WifiBinding? localBinding;
    for (final record in controller.records) {
      if (record.deviceId == deviceId && record.state == 'active') {
        localBinding = record;
        break;
      }
    }
    if (localBinding != null) {
      try {
        final remote = await controller.request('wifi.bind.status',
            extra: {'tokenId': localBinding.tokenId});
        if (remote['bindingState'] == 'active') {
          if (controller.selected?.tokenId != localBinding.tokenId) {
            controller.select(localBinding);
          }
          return localBinding;
        }
      } catch (_) {
        // 本机记录可能已被设备撤销，下面通过当前蓝牙会话重新绑定。
      }
    }
    await controller.bindWithinCurrentOperation(
        setupSecret:
            config?.serviceType == 'remote' ? config?.mqttPassword : null);
    final binding = controller.selected;
    if (binding == null ||
        binding.deviceId != deviceId ||
        binding.state != 'active') {
      throw StateError('此手机尚未完成设备绑定');
    }
    return binding;
  }

  Future<Map<String, dynamic>?> _waitForMqttConnection(
      {String? expectedTransport}) async {
    final session = _bleSession;
    final timeout = expectedTransport == 'remote'
        ? const Duration(seconds: 90)
        : const Duration(seconds: 15);
    final deadline = DateTime.now().add(timeout);
    Map<String, dynamic>? latest;
    while (mounted &&
        widget.ble.isConnected &&
        DateTime.now().isBefore(deadline)) {
      try {
        latest = await controller.request('wifi.mqtt.status');
      } catch (_) {
        // BLE 可能在设备重启 MQTT 客户端时断开；保留扫码配置供用户重试。
        break;
      }
      if (!mounted || session != _bleSession) return null;
      mqttStatus = latest;
      final actualTransport = latest['transport']?.toString();
      if (expectedTransport != null &&
          actualTransport != null &&
          actualTransport != expectedTransport) {
        throw StateError(expectedTransport == 'remote'
            ? '此设备安装的是 NAS 固件，请刷入 Remote 固件后再配置远程 Broker'
            : '此设备安装的是 Remote 固件，请使用远程服务配置');
      }
      if (latest['configurationState'] == 'rolled_back') {
        throw StateError('新 Broker 未能在设备确认窗口内连接，已恢复之前的配置。请检查地址、端口和账号后重试');
      }
      if (latest['serviceAuthRequired'] == true) {
        throw StateError('设备尚未完成服务授权（或重启后预配对窗口已关闭），请重新配置 MQTT 并完成服务绑定');
      }
      // 配置命令返回后，旧 MQTT 客户端可能仍短暂显示 connected；只有设备
      // 已将候选 Broker 提升为 active，才算新配置连接成功。
      if (mqttSetupReady(latest)) {
        return latest;
      }
      if (DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    return null;
  }

  Future<bool> _waitForFreshNasState(WifiBinding binding) async {
    final session = _bleSession;
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (mounted &&
        session == _bleSession &&
        DateTime.now().isBefore(deadline)) {
      final result = await controller.gatewayTransport.tryReadState(binding);
      if (!mounted || session != _bleSession) return false;
      final body = result?.body;
      if (freshGatewayState(result?.statusCode, body,
          deviceId: binding.deviceId, tokenId: binding.tokenId)) {
        _gatewayAccessDeviceId = binding.deviceId;
        _gatewayAccessTokenId = binding.tokenId;
        _gatewayAccessValid = true;
        _gatewayAccessRejected = false;
        _gatewayAccessMessage = '网关授权和设备状态均可用';
        controller.status = body;
        controller.changed();
        return true;
      }
      if (DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      }
    }
    return false;
  }

  Future<void> _showNasMqttReadyPrompt() async {
    final switchToMqtt = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('MQTT 网关已连接'),
            content:
                const Text('设备已连接 MQTT 网关，实时状态也已读取。现在切换到 MQTT 网关控制并返回首页吗？'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('确认并切换'),
              ),
            ],
          ),
        ) ??
        false;
    if (switchToMqtt && mounted) {
      // 扫码配置完成后直接进入首页的统一切换流程，避免依赖多层路由
      // 逐级转发 bool 结果；若检查失败，首页会说明原因并保留当前页面。
      final switchToNasMqtt = widget.onSwitchToNasMqtt;
      if (switchToNasMqtt != null) {
        await switchToNasMqtt();
      } else if (mounted) {
        Navigator.of(context).pop(true);
      }
    }
  }

  Future<void> configureMqtt() async {
    final session = _bleSession;
    void checkSession() {
      if (!mounted || session != _bleSession || !widget.ble.isConnected) {
        throw StateError('蓝牙连接已变化，请重新确认目标设备');
      }
    }

    Map<String, dynamic>? current;
    await controller.run(() async {
      current = await controller.request('wifi.mqtt.status');
    }, clearData: false);
    if (!mounted || controller.error != null) return;
    if (session != _bleSession) return;
    mqttStatus = current;
    final gateway = await controller.gatewayTransport.loadConfig();
    if (!mounted) return;
    final gatewayHost = Uri.tryParse(gateway['url'] ?? '')?.host ?? '';
    final brokerHost = TextEditingController(
        text: current?['host']?.toString() ?? gatewayHost);
    final brokerPort =
        TextEditingController(text: current?['port']?.toString() ?? '1883');
    final username = TextEditingController();
    final password = TextEditingController();
    final configure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('配置 MQTT 网关'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('此处通过蓝牙把 Broker 地址和 MQTT 账号写入设备。'
                '账号由网关管理员提供，不是网关登录账号。'),
            TextField(
              controller: brokerHost,
              decoration: const InputDecoration(
                  labelText: 'Broker 地址',
                  hintText: '例如 192.168.1.20',
                  helperText: '远程网关填公网域名；NAS 网关填其局域网地址。'),
              keyboardType: TextInputType.url,
              autocorrect: false,
              textCapitalization: TextCapitalization.none,
            ),
            TextField(
              controller: brokerPort,
              decoration: const InputDecoration(labelText: 'MQTT 端口'),
              keyboardType: TextInputType.number,
            ),
            TextField(
              controller: username,
              decoration: const InputDecoration(
                  labelText: 'MQTT 用户名', hintText: '部署配置中的 MQTT_USERNAME'),
              autocorrect: false,
            ),
            TextField(
              controller: password,
              decoration: const InputDecoration(
                  labelText: 'MQTT 密码',
                  helperText: '与 NAS .env 和 Mosquitto 完全一致；建议使用至少 24 位随机密码'),
              autocorrect: false,
              textCapitalization: TextCapitalization.none,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => showNasSetupGuide(context),
                icon: const Icon(Icons.help_outline),
                label: const Text('在哪里查看 MQTT 账号？'),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('保存并连接')),
        ],
      ),
    );
    if (configure == true && mounted) {
      _nasMqttStateReady = false;
      final port = int.tryParse(brokerPort.text.trim());
      await controller.run(() async {
        if (port == null ||
            port < 1 ||
            port > 65535 ||
            brokerHost.text.trim().isEmpty ||
            username.text.trim().isEmpty ||
            password.text.isEmpty) {
          throw StateError('请检查 NAS 地址、1–65535 端口、MQTT 用户名和密码');
        }
        checkSession();
        final binding = await _ensureCurrentPhoneBinding();
        checkSession();
        await controller.request('wifi.mqtt.configure', extra: {
          'payload': {
            'host': brokerHost.text.trim(),
            'port': port,
            'username': username.text.trim(),
            'password': password.text,
          }
        });
        checkSession();
        final confirmed = await _waitForMqttConnection(
            expectedTransport: current?['transport']?.toString());
        checkSession();
        if (mqttSetupReady(confirmed)) {
          _nasMqttStateReady = await _waitForFreshNasState(binding);
        }
      }, clearData: false);
    }
    _disposeLater([brokerHost, brokerPort, username, password]);
    if (!mounted) return;
    setState(() {});
    if (configure == true && controller.error != null) {
      TopToast.show(context, 'MQTT 网关 配置未完成：${controller.error}');
    } else if (configure == true && _nasMqttStateReady) {
      await _showNasMqttReadyPrompt();
    } else if (configure == true) {
      TopToast.show(context, '配置已写入，但尚未确认 MQTT 网关 实时状态；可稍后刷新，无需重新填写。');
    }
  }

  void _invalidateGatewayAccess() {
    _gatewayAccessGeneration++;
    _gatewayAccessChecking = false;
    _gatewayAccessValid = false;
    _gatewayAccessRejected = false;
    _gatewayAccessMessage = null;
    controller.status = null;
  }

  Future<void> _bindSavedGateway() async {
    final session = _bleSession;
    if (!await confirm('绑定此设备', '请确认蓝牙连接的是要绑定的设备，将使用已保存的网关进行授权。') ||
        !mounted ||
        session != _bleSession ||
        !widget.ble.isConnected) return;
    await controller.bind();
    if (!mounted || session != _bleSession || controller.error != null) return;
    await _refreshGatewayAccess();
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final b = c.selected;
    final s = c.status;
    final gateway = gatewayConfig;
    final gatewayConfigured =
        (gateway?['certificatePin']?.isNotEmpty ?? false) &&
            (gateway?['url']?.isNotEmpty ?? false);
    final gatewayEnabled = gateway?['enabled'] == 'true' && gatewayConfigured;
    final deviceGateway =
        DeviceGatewayState.resolve(widget.ble.isConnected, mqttStatus);
    final stateAgeMs = s?['stateAgeMs'] ?? s?['sampleAgeMs'];
    final accessMatches = _gatewayAccessMatchesSelection;
    final gatewayAuthorized = accessMatches && _gatewayAccessValid;
    final canVerifyGateway = b != null &&
        b.state == 'active' &&
        !_gatewayAccessChecking &&
        !(accessMatches && _gatewayAccessRejected) &&
        !c.busy;
    // 让页面先按本机有效记录提供操作入口；网关仍会验证 Bearer。
    // 首次 listApps 请求还在路上时不能要求用户额外点一次“验证网关”。
    final canGenerateJoinCode = b != null &&
        b.state == 'active' &&
        gatewayConfigured &&
        !(accessMatches && _gatewayAccessRejected) &&
        !c.busy;
    final body = SingleChildScrollView(
        key: const PageStorageKey("wifi-binding-nas-list"),
        padding: const EdgeInsets.all(16),
        // 用 Column 而不是 ListView：本页 children 数量随 records/status 变化，
        // Sliver 的按索引复用会让 element 树错位（sliver_multi_box_adaptor 断言）。
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_managingApps) const LinearProgressIndicator(),
          if (c.records.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              // 用字符串键而不是对象值：避免同值多 item 与对象引用比较的断言。
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                key: ValueKey('device-selector-${c.records.length}'),
                value: b == null || !c.records.any((r) => r == b)
                    ? null
                    : '${b.deviceId}:${b.tokenId}',
                decoration: const InputDecoration(labelText: '选择设备'),
                items: [
                  for (final record in c.records)
                    DropdownMenuItem(
                      value: '${record.deviceId}:${record.tokenId}',
                      child: Text('设备 ${record.deviceId.substring(0, 8)} · '
                          '${record.state == 'active' ? '已绑定' : '需处理'}'),
                    ),
                ],
                onChanged: c.busy
                    ? null
                    : (key) {
                        if (key == null) return;
                        for (final record in c.records) {
                          if ('${record.deviceId}:${record.tokenId}' == key) {
                            c.select(record);
                            unawaited(_refreshGatewayAccess(binding: record));
                            return;
                          }
                        }
                      },
              ),
            ),
          ListenableBuilder(
              listenable: widget.liveController ?? c,
              builder: (context, _) {
                final live = widget.liveController;
                final sameDevice = live != null &&
                    live.nasMqttActive &&
                    b != null &&
                    live.activeBinding?.deviceId == b.deviceId &&
                    live.activeBinding?.tokenId == b.tokenId;
                return GatewayOverview(
                  online: sameDevice ? !live.nasStateStale : null,
                  verified: gatewayAuthorized,
                  device: b?.deviceId.substring(0, 8),
                  channel: deviceGateway,
                  active: b?.state == 'active',
                  busy: c.busy,
                  checking: _gatewayAccessChecking,
                  rejected: accessMatches && _gatewayAccessRejected,
                  accessMessage: accessMatches ? _gatewayAccessMessage : null,
                  pendingSetup: _pendingNasSetupConfig != null,
                  onScan: importNasSetupQr,
                  onJoin: joinWithCode,
                  onRetry: applyPendingNasMqttConfig,
                  onVerify: canVerifyGateway ? () => _verifyNasState(b) : null,
                );
              }),
          const SizedBox(height: 12),
          if (s != null && s['deviceId'] == b?.deviceId && b != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const Icon(Icons.check_circle_outline),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text('上次读取的设备状态',
                              style: Theme.of(context).textTheme.titleSmall)),
                    ]),
                    const SizedBox(height: 8),
                    Text([
                      if (s['fan'] is bool) s['fan'] == true ? '风机运行中' : '风机已停',
                      if (s['mode'] is String)
                        DeviceStatusPresenter.modeTagName(s['mode']),
                      if (s['firmware'] != null) '固件 ${s['firmware']}',
                    ].join(' · ')),
                    Text('网关收到状态 ${_stateAgeLabel(stateAgeMs)}'),
                  ],
                ),
              ),
            ),
          if (c.hasPendingControl)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('上一条 MQTT 控制结果待核对',
                        style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text(
                        '${_pendingAgeLabel(c.pendingRequestAgeMs, c.pendingRequestAgeEstimated)}。上次操作可能已执行，请先检查设备状态。'),
                    TextButton(
                      onPressed: c.busy
                          ? null
                          : () async {
                              if (await confirm('结束上次控制结果确认',
                                      '请先核对设备实际状态。结束确认后，下一次操作会发送新命令。',
                                      confirmLabel: '我已核对并结束') &&
                                  mounted) {
                                await c.finishPendingConfirmation();
                              }
                            },
                      child: const Text('核对设备后结束确认'),
                    ),
                  ],
                ),
              ),
            ),
          if (c.controlNotice != null || c.error != null)
            Card(
              color: c.error == null
                  ? Theme.of(context).colorScheme.secondaryContainer
                  : Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(c.error ?? c.controlNotice!),
              ),
            ),
          const SizedBox(height: 8),
          if (b?.state == 'active')
            AppExpansionTile(
              key: const PageStorageKey('gateway-members'),
              leading: const Icon(Icons.group_outlined),
              title: const Text('家庭成员'),
              subtitle: const Text('邀请其他手机、加入或管理授权'),
              children: [
                AppListTile(
                    title: const Text('邀请其他手机'),
                    subtitle: Text(!gatewayConfigured
                        ? '请先设置手机端网关'
                        : accessMatches && _gatewayAccessRejected
                            ? '这部手机需要重新加入'
                            : '生成一次性二维码或复制加入码'),
                    onTap: canGenerateJoinCode ? () => showJoinCode(b) : null),
                AppListTile(
                    title: const Text('我有加入码'),
                    onTap: c.busy ? null : joinWithCode),
                AppListTile(
                    title: const Text('已授权手机'),
                    subtitle:
                        Text(gatewayAuthorized ? '查看成员或撤销访问权限' : '请先验证手机授权'),
                    onTap: c.busy || _managingApps || !gatewayAuthorized
                        ? null
                        : manageClients),
              ],
            ),
          GatewaySettings(
            channel: deviceGateway,
            address: gatewayConfigured ? (gateway?['url']) : null,
            enabled: gatewayEnabled,
            onWifi: c.busy || widget.onOpenWifiProvisioning == null
                ? null
                : _changeWifi,
            onScan: c.busy ? null : importNasSetupQr,
            onBind: c.busy || !widget.ble.isConnected || !gatewayConfigured
                ? null
                : _bindSavedGateway,
            onBroker: c.busy || !widget.ble.isConnected ? null : configureMqtt,
            onGateway: c.busy ? null : configureNasGateway,
            onHelp: () => showNasSetupGuide(context),
          ),
          AppExpansionTile(
            key: const PageStorageKey('gateway-recovery'),
            leading: const Icon(Icons.build_outlined),
            title: const Text('绑定与恢复'),
            subtitle: const Text('恢复绑定、移除记录或重置授权'),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              const Text('这部手机'),
              if (b != null)
                AppListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('绑定状态'),
                  subtitle: Text(gatewayAuthorized ? '手机授权已验证' : '本机记录尚未验证'),
                  trailing: TextButton(
                    onPressed: c.busy || !widget.ble.isConnected
                        ? null
                        : _bindSavedGateway,
                    child: const Text('绑定 / 恢复'),
                  ),
                ),
              if (b != null)
                AppListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('移除本机记录'),
                  subtitle: const Text('只清理本机记录，不会撤销设备端授权'),
                  onTap: c.busy
                      ? null
                      : () async {
                          if (await confirm('移除本机记录', '设备仍保留对此手机的授权。') &&
                              mounted) {
                            await c.run(c.removeSelected);
                          }
                        },
                ),
              AppListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('重置本机 WiFi 凭据'),
                subtitle: const Text('仅用于安全存储损坏后的恢复；需重新绑定'),
                onTap: c.busy
                    ? null
                    : () async {
                        if (await confirm('重置本机 WiFi 凭据',
                                '删除本机保存的 WiFi 凭据和加密密钥。设备端授权不会删除。') &&
                            mounted) {
                          await c.resetLocalRecords();
                        }
                      },
              ),
              const Divider(height: 32),
              Text('影响所有手机',
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
              AppListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('重置设备服务授权'),
                subtitle: const Text('需要连接蓝牙，重置后所有手机都要重新加入'),
                textColor: Theme.of(context).colorScheme.error,
                onTap: c.busy || !widget.ble.isConnected
                    ? null
                    : () async {
                        if (await confirm(
                                '重置设备服务授权', '将清除设备和网关的授权信息，所有手机都要重新加入。确定重置？') &&
                            mounted) {
                          await c.resetDeviceServiceAuthorization();
                        }
                      },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('固件升级请在首页连接蓝牙后操作。',
              style: Theme.of(context).textTheme.bodySmall),
        ]));
    return Scaffold(
        appBar: AppBar(title: const Text('设备管理')),
        body: SafeArea(
            child: AbsorbPointer(absorbing: _managingApps, child: body)));
  }
}
