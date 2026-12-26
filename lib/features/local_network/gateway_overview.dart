import 'package:flutter/material.dart';
import 'device_gateway_state.dart';

/// 设备通道、手机凭据、网关实时状态各自独立。
class GatewayOverview extends StatelessWidget {
  const GatewayOverview({
    super.key,
    this.online,
    this.verified = false,
    required this.device,
    required this.channel,
    required this.busy,
    required this.active,
    required this.rejected,
    required this.checking,
    required this.accessMessage,
    required this.pendingSetup,
    required this.onScan,
    required this.onJoin,
    required this.onRetry,
    required this.onVerify,
  });

  final bool? online;
  final bool verified;
  final String? device;
  final DeviceGatewayState channel;
  final bool busy, active, rejected, checking, pendingSetup;
  final String? accessMessage;
  final VoidCallback onScan, onJoin, onRetry;
  final VoidCallback? onVerify;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bluetooth = channel != DeviceGatewayState.disconnected;
    final needsSetup = channel == DeviceGatewayState.authorizationRequired ||
        channel == DeviceGatewayState.unconfigured;
    final (label, icon, action) = switch (channel) {
      _ when pendingSetup && bluetooth => ('继续配置网关', Icons.refresh, onRetry),
      _ when rejected => ('使用邀请重新加入', Icons.group_add_outlined, onJoin),
      _ when active && !needsSetup => (
          verified ? '刷新状态' : '验证授权并读取状态',
          Icons.sync,
          onVerify
        ),
      _ => ('扫描或导入配置码', Icons.qr_code_scanner, onScan),
    };
    final message = checking
        ? '正在核对手机授权…'
        : rejected
            ? '手机授权已失效，请重新加入或恢复绑定。'
            : active
                ? accessMessage ?? '已保存本机绑定，等待验证。'
                : '首次设置需要连接 WiFi。家人已绑定时，可以直接用邀请加入。';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(device == null ? '连接设备' : '设备 $device',
            style: theme.textTheme.titleLarge),
        const SizedBox(height: 18),
        _line(
            context,
            Icons.hub_outlined,
            '设备与网关',
            online == true
                ? '设备在线'
                : online == false
                    ? '设备状态未更新，请刷新或检查设备网络'
                    : bluetooth
                        ? channel.message
                        : '通过网关读取状态，修改设备网络才需要蓝牙。'),
        const Divider(height: 28),
        _line(
            context,
            Icons.phone_android,
            '这部手机',
            online == true && verified && !checking && !rejected
                ? '已授权 · 可以控制设备'
                : message,
            warning: rejected),
        if (pendingSetup) ...[
          const SizedBox(height: 12),
          Text(
              bluetooth
                  ? '配置码仅暂存在本页，请核对蓝牙设备后继续。'
                  : '已暂存配置码。连接蓝牙后可继续，离开本页后需重新导入。',
              style: theme.textTheme.bodySmall),
        ] else if (!bluetooth && !active) ...[
          const SizedBox(height: 12),
          Text('当前只能保存网关地址。写入设备前需连接蓝牙。', style: theme.textTheme.bodySmall),
        ],
        const SizedBox(height: 18),
        FilledButton.icon(
            onPressed: busy || checking ? null : action,
            icon: Icon(icon, size: 20),
            label: Text(label)),
        if (!active && !rejected)
          TextButton(
              onPressed: busy ? null : onJoin, child: const Text('我有加入码')),
        if (busy && !checking) ...[
          const SizedBox(height: 8),
          const Text('正在处理，请稍候…', textAlign: TextAlign.center),
        ],
      ]),
    );
  }

  Widget _line(BuildContext context, IconData icon, String name, String message,
      {bool warning = false}) {
    final theme = Theme.of(context);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon,
          size: 21,
          color: warning ? theme.colorScheme.error : theme.colorScheme.primary),
      const SizedBox(width: 12),
      Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(name, style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(message,
            style: theme.textTheme.bodyMedium?.copyWith(
                color: warning
                    ? theme.colorScheme.error
                    : theme.colorScheme.onSurfaceVariant)),
      ])),
    ]);
  }
}
