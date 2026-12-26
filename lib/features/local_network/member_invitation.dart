import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

class MemberInvitation {
  const MemberInvitation(this.url, this.pin, this.code, this.deviceId);
  final String url, pin, code, deviceId;

  String get encoded =>
      base64Url.encode(utf8.encode('$url|$pin|$code|$deviceId'));

  static MemberInvitation? parse(String text) {
    if (text.length > 4096) return null;
    try {
      final fields = utf8.decode(base64Url.decode(text.trim())).split('|');
      if (fields.length != 4) return null;
      final uri = Uri.tryParse(fields[0]);
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment ||
          (uri.path.isNotEmpty && uri.path != '/') ||
          uri.port < 1 ||
          uri.port > 65535 ||
          !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(fields[1]) ||
          !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(fields[2]) ||
          !RegExp(r'^[0-9a-f]{32}$').hasMatch(fields[3])) return null;
      return MemberInvitation(
          fields[0], fields[1].toLowerCase(), fields[2], fields[3]);
    } on FormatException {
      return null;
    }
  }
}

class MemberInviteDialog extends StatefulWidget {
  const MemberInviteDialog(
      {required this.invitation, this.expiresAt, super.key});
  final MemberInvitation invitation;
  final DateTime? expiresAt;
  @override
  State<MemberInviteDialog> createState() => _MemberInviteDialogState();
}

class _MemberInviteDialogState extends State<MemberInviteDialog> {
  String? feedback;
  Future<void> copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.invitation.encoded));
      if (mounted) setState(() => feedback = '加入码已复制');
    } catch (_) {
      if (mounted) setState(() => feedback = '复制失败，请重试或让对方扫码。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final end = widget.expiresAt;
    final when = end == null
        ? ''
        : '，${end.month} 月 ${end.day} 日 ${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')} 前有效';
    return Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 390),
            child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('邀请其他手机',
                          style: Theme.of(context).textTheme.titleLarge),
                      const SizedBox(height: 8),
                      const Text('此码由已授权手机生成。在另一部手机上选择「我有加入码」，扫描下方二维码。'),
                      const SizedBox(height: 16),
                      Center(
                          child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 268),
                              child: AspectRatio(
                                  aspectRatio: 1,
                                  child: QrImageView(
                                      data: widget.invitation.encoded,
                                      padding: const EdgeInsets.all(16),
                                      backgroundColor: Colors.white,
                                      errorCorrectionLevel:
                                          QrErrorCorrectLevel.M)))),
                      const SizedBox(height: 12),
                      Text(
                          '设备 ${widget.invitation.deviceId.substring(0, 8)} · 仅限一次$when',
                          style: Theme.of(context).textTheme.bodySmall),
                      if (feedback != null)
                        Semantics(liveRegion: true, child: Text(feedback!)),
                      const SizedBox(height: 12),
                      Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
                        TextButton(onPressed: copy, child: const Text('复制加入码')),
                        FilledButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('完成')),
                      ])
                    ]))));
  }
}

class MemberJoinDialog extends StatefulWidget {
  const MemberJoinDialog({required this.scan, super.key});
  final Future<String?> Function(BuildContext) scan;
  @override
  State<MemberJoinDialog> createState() => _MemberJoinDialogState();
}

class _MemberJoinDialogState extends State<MemberJoinDialog> {
  final name = TextEditingController();
  final code = TextEditingController();
  MemberInvitation? invitation;
  bool invalid = false;

  void update(String text) {
    final value = MemberInvitation.parse(text);
    setState(() {
      invitation = value;
      invalid = text.trim().isNotEmpty && value == null;
    });
  }

  @override
  void dispose() {
    name.dispose();
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = invitation;
    return AlertDialog(
        scrollable: true,
        title: Text(value == null ? '我有加入码' : '确认加入设备'),
        insetPadding: const EdgeInsets.all(16),
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (value == null) ...[
                OutlinedButton.icon(
                    onPressed: () async {
                      FocusScope.of(context).unfocus();
                      final result = await widget.scan(context);
                      if (!mounted || result == null || result.isEmpty) return;
                      // 误扫的网关码可能包含密码，扫码结果只做校验，不写入输入框。
                      update(result);
                    },
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('扫描邀请二维码')),
                const SizedBox(height: 12),
                TextField(
                    controller: code,
                    autocorrect: false,
                    textCapitalization: TextCapitalization.none,
                    onChanged: update,
                    decoration: InputDecoration(
                        labelText: '或粘贴加入码',
                        errorMaxLines: 3,
                        errorText: invalid
                            ? '请使用完整的成员加入码，网关配置码请到「网络与网关设置」导入。'
                            : null)),
              ] else ...[
                Text('设备 ${value.deviceId.substring(0, 8)}'),
                Text(value.url, style: Theme.of(context).textTheme.bodySmall),
                Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                        onPressed: () {
                          code.clear();
                          update('');
                        },
                        child: const Text('更换邀请'))),
                const SizedBox(height: 8),
                TextField(
                    key: const ValueKey('member-name'),
                    controller: name,
                    maxLength: 24,
                    decoration: const InputDecoration(
                        labelText: '手机名称（选填）', counterText: '')),
              ]
            ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
              onPressed: value == null
                  ? null
                  : () => Navigator.pop(context, (value, name.text.trim())),
              child: const Text('加入')),
        ]);
  }
}
