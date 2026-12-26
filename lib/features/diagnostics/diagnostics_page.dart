import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme/mimivent_theme.dart';
import '../../core/diagnostics/app_diagnostics_log.dart';
import '../../data/mimivent_controller.dart';
import '../local_network/wifi_binding_and_nas_page.dart';
import '../../shared/widgets/top_toast.dart';

enum _DiagnosticsMenuAction { toggleCapture, networkSettings, clearLogs }

/// 显示可在断开蓝牙时读取的本地 BLE 与设备接口事务记录。
class DiagnosticsPage extends StatelessWidget {
  const DiagnosticsPage({required this.log, this.controller, super.key});

  final AppDiagnosticsLog log;
  final MimiVentController? controller;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('设备诊断'),
          actions: [
            TextButton.icon(
              onPressed: () => _confirmAndCopyLogs(context),
              icon: const Icon(Icons.copy_all_rounded, size: 18),
              label: const Text('导出'),
            ),
            AnimatedBuilder(
              animation: log,
              builder: (context, _) => PopupMenuButton<_DiagnosticsMenuAction>(
                tooltip: '更多诊断操作',
                onSelected: (action) {
                  switch (action) {
                    case _DiagnosticsMenuAction.toggleCapture:
                      if (log.isCapturingStatusPolls) {
                        log.stopStatusPollCapture();
                      } else {
                        log.startStatusPollCapture();
                      }
                    case _DiagnosticsMenuAction.networkSettings:
                      _openNetworkSettings(context);
                    case _DiagnosticsMenuAction.clearLogs:
                      _confirmClear(context);
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: _DiagnosticsMenuAction.toggleCapture,
                    child: Text(log.isCapturingStatusPolls
                        ? '结束原始状态抓取'
                        : '开始原始状态抓取（5 分钟）'),
                  ),
                  if (controller != null)
                    const PopupMenuItem(
                      value: _DiagnosticsMenuAction.networkSettings,
                      child: Text('设备管理（网络与绑定）'),
                    ),
                  PopupMenuItem(
                    value: _DiagnosticsMenuAction.clearLogs,
                    child: Text(
                      '清空本机日志',
                      style:
                          TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        body: DecoratedBox(
          decoration:
              const BoxDecoration(gradient: MimiVentColors.pageGradient),
          child: SafeArea(
            top: false,
            child: Column(children: [
              AnimatedBuilder(
                animation: controller == null
                    ? log
                    : Listenable.merge([log, controller!]),
                builder: (context, _) {
                  final entries = log.entries;
                  final latestAt = entries.isEmpty
                      ? '暂无记录'
                      : _formatTimestamp(entries.first.timestamp);
                  return Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(.04),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white.withOpacity(.08)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Expanded(
                            child: Text(
                              '当前连接：${_connectionSummary()}',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600),
                            ),
                          ),
                          Text(
                            '${entries.length}/${AppDiagnosticsLog.maxEntries} 条',
                            style: const TextStyle(
                                color: MimiVentColors.muted,
                                fontSize: 11,
                                fontFamily: 'monospace'),
                          ),
                        ]),
                        const SizedBox(height: 4),
                        Text(
                          log.isCapturingStatusPolls
                              ? '本机日志（含原始状态抓取） · 最近更新 $latestAt · 长按可复制单条'
                              : '本机诊断日志（仅保存在手机） · 最近更新 $latestAt · 长按可复制单条',
                          style: TextStyle(
                              color: log.isCapturingStatusPolls
                                  ? MimiVentColors.amber
                                  : MimiVentColors.muted,
                              fontSize: 11),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const Divider(height: 1, color: Color(0x22FFFFFF)),
              Expanded(
                child: AnimatedBuilder(
                  animation: log,
                  builder: (context, _) {
                    final entries = log.entries;
                    if (entries.isEmpty) {
                      return const Center(
                        child: Text('暂无日志',
                            style: TextStyle(
                                color: MimiVentColors.muted, fontSize: 13)),
                      );
                    }
                    return ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 18),
                      itemCount: entries.length,
                      itemBuilder: (context, index) =>
                          _DiagnosticLogLine(entry: entries[index]),
                    );
                  },
                ),
              ),
            ]),
          ),
        ),
      );

  String _connectionSummary() {
    final c = controller;
    if (c == null) return '未关联会话';
    if (c.offlineViewing) return '离线查看（仅本机缓存）';
    if (c.nasMqttActive) {
      final prefix = switch (c.status?.transportTarget) {
        'remote' => '远程网关',
        'nas' => 'NAS 网关',
        _ => 'MQTT 网关',
      };
      return c.nasStateStale ? '$prefix · 状态未更新' : '$prefix · 在线';
    }
    if (c.bluetoothControlReady) return '蓝牙 · 已连接';
    return '未连接设备';
  }

  Future<void> _openNetworkSettings(BuildContext context) async {
    final c = controller;
    if (c == null) return;
    final switchToMqtt = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => WifiBindingAndNasPage(
          ble: c.ble,
          initialBinding: c.activeBinding,
          liveController: c,
        ),
      ),
    );
    if (switchToMqtt == true && context.mounted) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _confirmAndCopyLogs(BuildContext context) async {
    if (log.entries.isEmpty) {
      TopToast.show(context, '当前暂无可导出的日志');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('导出诊断日志？'),
        content: const Text(
          '日志中可能包含设备标识、网关地址或请求编号。复制后如需发给他人排查，请先检查并隐去敏感信息。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认复制'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await Clipboard.setData(ClipboardData(text: log.exportText()));
    if (!context.mounted) return;
    TopToast.show(context, '日志已复制，分享前请检查敏感信息');
  }

  Future<void> _confirmClear(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空设备日志？'),
        content: const Text('清空后无法恢复。新的设备交互会继续记录。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed == true) await log.clear();
  }

  static String _formatTimestamp(DateTime value) {
    String two(int number) => number.toString().padLeft(2, '0');
    String three(int number) => number.toString().padLeft(3, '0');
    return '${two(value.month)}-${two(value.day)} '
        '${two(value.hour)}:${two(value.minute)}:${two(value.second)}.'
        '${three(value.millisecond)}';
  }
}

class _DiagnosticLogLine extends StatelessWidget {
  const _DiagnosticLogLine({required this.entry});

  final DiagnosticLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final color = switch (entry.level) {
      MimiVentDiagnosticLevel.info => MimiVentColors.mint,
      MimiVentDiagnosticLevel.warning => MimiVentColors.amber,
      MimiVentDiagnosticLevel.error => MimiVentColors.red,
    };
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x1FFFFFFF))),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, runSpacing: 3, children: [
          Text(_formatTimestamp(entry.timestamp),
              style: const TextStyle(
                  color: MimiVentColors.muted,
                  fontSize: 10,
                  fontFamily: 'monospace')),
          Text(entry.level.name.toUpperCase(),
              style: TextStyle(
                  color: color,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  fontFamily: 'monospace')),
          Text(entry.category,
              style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 10,
                  fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 4),
        SelectableText(
          entry.message,
          style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              height: 1.38,
              fontFamily: 'monospace'),
        ),
      ]),
    );
  }

  String _formatTimestamp(DateTime value) {
    String two(int number) => number.toString().padLeft(2, '0');
    String three(int number) => number.toString().padLeft(3, '0');
    return '${two(value.month)}-${two(value.day)} '
        '${two(value.hour)}:${two(value.minute)}:${two(value.second)}.'
        '${three(value.millisecond)}';
  }
}
