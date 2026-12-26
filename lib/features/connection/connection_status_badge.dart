import 'package:flutter/material.dart';

import '../../data/device_connection_manager.dart';

class ConnectionStatusBadge extends StatelessWidget {
  const ConnectionStatusBadge({
    required this.connection,
    this.nasStateStale = false,
    this.offline = false,
    this.target,
    this.onTap,
    super.key,
  });

  final DeviceConnectionManager connection;
  final String? target;
  final bool nasStateStale;
  final bool offline;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: connection,
        builder: (context, _) {
          final unavailable = !offline &&
              nasStateStale &&
              connection.channel == DeviceChannel.nasMqtt;
          final color = offline
              ? const Color(0xFF9CB0A8)
              : switch (connection.channel) {
                  DeviceChannel.nasMqtt when unavailable =>
                    const Color(0xFFFF8A80),
                  DeviceChannel.nasMqtt => const Color(0xFF6FE3C1),
                  DeviceChannel.ble => const Color(0xFF8DB7FF),
                  DeviceChannel.none => const Color(0xFFFF8A80),
                };
          final icon = offline
              ? Icons.offline_bolt_outlined
              : switch (connection.channel) {
                  DeviceChannel.nasMqtt => Icons.cloud_sync_outlined,
                  DeviceChannel.ble => Icons.bluetooth,
                  DeviceChannel.none => Icons.link_off,
                };
          return Material(
            color: color.withOpacity(.12),
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(20),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, size: 13, color: color),
                  const SizedBox(width: 4),
                  Text(
                      offline
                          ? '离线查看'
                          : unavailable
                              ? '网关暂不可控'
                              : switch (connection.channel) {
                                  DeviceChannel.ble => '蓝牙 · 已连接',
                                  DeviceChannel.nasMqtt => switch (target) {
                                      'remote' => '远程 · 在线',
                                      'nas' => 'NAS · 在线',
                                      _ => 'MQTT · 在线'
                                    },
                                  DeviceChannel.none => connection.label
                                },
                      style: TextStyle(
                          color: color,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600)),
                ]),
              ),
            ),
          );
        },
      );
}
