// UI helpers are split into parts to keep the dashboard organized by responsibility.
// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api
part of 'dashboard_page.dart';

extension _DashboardStatusCards on _DashboardPageState {
  Widget _profileBar(DeviceStatus status) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: const Color(0xFF0D1A17),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: TimingProfile.values.map((profile) {
              final selected = profile == c.profile;
              final accent = profile == TimingProfile.dev
                  ? MimiVentColors.amber
                  : MimiVentColors.mint;
              return Expanded(
                child: Semantics(
                  button: true,
                  selected: selected,
                  label: '切换到${profile.label}',
                  child: InkWell(
                    onTap: c.busy ? null : () => _switchProfile(profile),
                    borderRadius: BorderRadius.circular(11),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      constraints: const BoxConstraints(minHeight: 44),
                      decoration: BoxDecoration(
                        color: selected
                            ? accent.withOpacity(.14)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(11),
                        border: selected
                            ? Border.all(color: accent.withOpacity(.28))
                            : null,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (selected) ...[
                            Icon(Icons.check_rounded, size: 16, color: accent),
                            const SizedBox(width: 5),
                          ],
                          Flexible(
                              child: Text(
                            profile.label,
                            style: TextStyle(
                                fontSize: 14,
                                color:
                                    selected ? accent : MimiVentColors.muted),
                          )),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _mismatchPanel(DeviceStatus status) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF17231F),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: MimiVentColors.amber.withOpacity(.32)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: MimiVentColors.amber.withOpacity(.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.sync_problem_rounded,
                  color: MimiVentColors.amber, size: 19),
            ),
            const SizedBox(width: 11),
            const Expanded(
              child: Padding(
                padding: EdgeInsets.only(top: 1),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('环境未同步',
                        style: TextStyle(
                            color: MimiVentColors.amber,
                            fontSize: 15,
                            fontWeight: FontWeight.w800)),
                    SizedBox(height: 3),
                    Text('为避免误操作，控制和配置暂时锁定。',
                        style: TextStyle(
                            color: MimiVentColors.muted,
                            fontSize: 11,
                            height: 1.35)),
                  ],
                ),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: _mismatchEnvironmentValue('APP 环境', c.profile.label)),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Icon(Icons.compare_arrows_rounded,
                  color: MimiVentColors.muted, size: 17),
            ),
            Expanded(
                child: _mismatchEnvironmentValue(
                    '设备环境', status.activeProfile.label)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: c.busy ? null : _switchDeviceToSelectedProfile,
                icon: const Icon(Icons.sync_rounded, size: 16),
                label: const Text('切换设备环境',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                style: FilledButton.styleFrom(
                  backgroundColor: MimiVentColors.amber,
                  foregroundColor: MimiVentColors.darkText,
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: c.busy ? null : _useDeviceProfile,
                icon: const Icon(Icons.device_hub_rounded, size: 16),
                label: const Text('App 跟随设备',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                style: OutlinedButton.styleFrom(
                  foregroundColor: MimiVentColors.mint,
                  side: BorderSide(color: MimiVentColors.mint.withOpacity(.35)),
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
            ),
          ]),
        ]),
      );

  Widget _mismatchEnvironmentValue(String label, String value) => Container(
        constraints: const BoxConstraints(minHeight: 54),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF0D1815),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: Colors.white.withOpacity(.055)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(label,
                style:
                    const TextStyle(color: MimiVentColors.muted, fontSize: 10)),
            const SizedBox(height: 2),
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700)),
          ],
        ),
      );

  Widget _tagShell(
    Widget content,
    Color color, {
    double backgroundOpacity = .09,
    double borderOpacity = .18,
  }) =>
      Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
        decoration: BoxDecoration(
            color: color.withOpacity(backgroundOpacity),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: color.withOpacity(borderOpacity))),
        child: content,
      );

  Widget _runtimeCard(DeviceStatus status) {
    final config = DeviceStatusPresenter.runtimeDescription(status,
        remainingMs: c.displayRemainingMs);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 13),
      decoration: BoxDecoration(
          color: const Color(0xFF10201D),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withOpacity(.05))),
      child: Column(children: [
        Row(children: [
          const Text('设备已生效',
              style: TextStyle(fontSize: 10, color: MimiVentColors.muted)),
          const Spacer(),
          _tagShell(
            Text(c.profile.label,
                style: TextStyle(
                    fontSize: 9,
                    color: c.profile == TimingProfile.dev
                        ? MimiVentColors.amber
                        : MimiVentColors.mint,
                    fontWeight: FontWeight.w700)),
            c.profile == TimingProfile.dev
                ? MimiVentColors.amber
                : MimiVentColors.mint,
            backgroundOpacity: .1,
            borderOpacity: 0,
          ),
        ]),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
            child: SizedBox(
              height: 44,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(config.$1,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 3),
                  Text(config.$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: MimiVentColors.muted, fontSize: 11)),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 78,
            child: _countdownBuilder(() {
              final liveConfig = DeviceStatusPresenter.runtimeDescription(
                  status,
                  remainingMs: c.displayRemainingMs);
              return Text(
                liveConfig.$3,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: MimiVentColors.mint,
                    fontSize: 17,
                    fontWeight: FontWeight.w800),
              );
            }),
          ),
        ]),
        const SizedBox(height: 9),
        Divider(height: 1, color: Colors.white.withOpacity(.07)),
        const SizedBox(height: 9),
        LayoutBuilder(
          builder: (context, constraints) {
            // 两列等宽并固定为三行，避免窄屏或较长时间文本把卡片撑宽。
            final chipWidth = (constraints.maxWidth - 6) / 2;
            final items = [
              _miniConfig('离开确认', status.leaveConfirmMs),
              _miniConfig('自动排风', status.autoExhaustMs),
              _miniConfig('临时排风', status.manualExhaustMs),
              _miniConfig('临时暂停', status.pauseMs),
              _miniConfig('启动冷静期', status.startupCooldownMs),
              if (c.settings?.supportsActivityValidation == true) ...[
                _miniConfig('持续活动', c.settings!.activityMinDurationMs),
                _miniConfig('30 秒内触发', 0,
                    value: '${c.settings!.activityMinTriggers} 次'),
              ],
            ];
            return Column(
              children: [
                for (var index = 0; index < items.length; index += 2) ...[
                  if (index > 0) const SizedBox(height: 6),
                  Row(
                    children: [
                      SizedBox(width: chipWidth, child: items[index]),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: chipWidth,
                        child: index + 1 < items.length
                            ? items[index + 1]
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ],
              ],
            );
          },
        ),
      ]),
    );
  }

  Widget _miniConfig(String label, int time, {String? value}) => _tagShell(
        RichText(
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          text: TextSpan(
            style: const TextStyle(fontSize: 9, color: MimiVentColors.muted),
            children: [
              TextSpan(text: '$label '),
              TextSpan(
                text: value ?? DurationFormatter.label(time),
                style: const TextStyle(
                    fontSize: 9,
                    color: Color(0xFFDCE9E3),
                    fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
        Colors.white,
        backgroundOpacity: .045,
        borderOpacity: .055,
      );

  Widget _sectionHeader(String title, String hint) => Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 4,
          children: [
            Text(title,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            Text(hint,
                style:
                    const TextStyle(fontSize: 12, color: MimiVentColors.muted))
          ]);

  Widget _settingsCard(TimingSettings settings, bool mismatch) {
    final draft = c.draftSettings ?? settings;
    final canEdit = !mismatch && !c.busy;
    final saved = settings.toJson();
    final changed =
        draft.toJson().entries.where((e) => saved[e.key] != e.value).length;
    Widget group(String label) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Align(
            alignment: Alignment.centerLeft,
            child: Text(label,
                style: const TextStyle(
                    color: MimiVentColors.mint,
                    fontSize: 12,
                    fontWeight: FontWeight.w600))));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(children: [
        Align(
            alignment: Alignment.centerLeft,
            child: Text(
                '${draft.supportsActivityValidation ? "连续活动 ${DurationFormatter.label(draft.activityMinDurationMs)}，或 30 秒内触发 ${draft.activityMinTriggers} 次，即确认活动。" : ""}'
                '${draft.leaveConfirmMs == 0 ? "离开后立即排风" : "离开 ${DurationFormatter.label(draft.leaveConfirmMs)} 后排风"} ${DurationFormatter.label(draft.autoExhaustMs)}。',
                style: const TextStyle(
                    fontSize: 13, height: 1.5, color: Colors.white70))),
        if (draft.supportsActivityValidation) ...[
          const Padding(
            padding: EdgeInsets.only(top: 4, bottom: 2),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('活动判断 · 满足任一条件',
                  style: TextStyle(
                      color: MimiVentColors.mint,
                      fontSize: 11,
                      fontWeight: FontWeight.w600)),
            ),
          ),
          _settingRow(
            '持续活动时长',
            '连续感应到活动的时间',
            'activityMinDurationMs',
            draft.activityMinDurationMs,
            allowZero: false,
            enabled: canEdit,
            options: const [
              TimeOption(5000, '5 秒'),
              TimeOption(10000, '10 秒'),
              TimeOption(30000, '30 秒'),
              TimeOption(60000, '1 分钟'),
            ],
          ),
          _settingRow(
            '30 秒内触发次数',
            '每次从静止到活动算一次',
            'activityMinTriggers',
            draft.activityMinTriggers,
            allowZero: false,
            enabled: canEdit,
            valueLabel: '${draft.activityMinTriggers} 次',
            options: const [
              TimeOption(1, '1 次'),
              TimeOption(2, '2 次'),
              TimeOption(3, '3 次'),
              TimeOption(5, '5 次'),
              TimeOption(10, '10 次'),
            ],
          ),
        ],
        group('自动排风'),
        _settingRow(
            '离开确认时间', '这段时间内没有活动才开始排风', 'leaveConfirmMs', draft.leaveConfirmMs,
            allowZero: true, enabled: canEdit),
        _settingRow('自动排风时长', '确认离开后开始计时', 'autoExhaustMs', draft.autoExhaustMs,
            allowZero: false, enabled: canEdit),
        group('临时控制'),
        _settingRow(
            '临时排风时长', '到时自动停止排风', 'manualExhaustMs', draft.manualExhaustMs,
            allowZero: false, enabled: canEdit),
        _settingRow('临时暂停时长', '到时恢复自动感应', 'pauseMs', draft.pauseMs,
            allowZero: false, enabled: canEdit),
        group('启动保护'),
        _settingRow(
            '启动冷静期', '重启后保持风机关闭', 'startupCooldownMs', draft.startupCooldownMs,
            allowZero: false, enabled: canEdit),
        const Divider(height: 15, color: Color(0x223E514A)),
        LayoutBuilder(builder: (context, constraints) {
          final status = Text(
            changed > 0 ? '有 $changed 项未保存 · 保存后写入设备' : '设备已生效',
            style: TextStyle(
              color: c.hasUnsavedSettings
                  ? MimiVentColors.amber
                  : MimiVentColors.muted,
              fontSize: 11,
            ),
          );
          final actions = Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (c.hasUnsavedSettings)
                  TextButton(
                      onPressed: canEdit ? c.discardSettingsDraft : null,
                      child: const Text('撤销修改'))
                else
                  TextButton(
                      onPressed: canEdit && !c.busy ? _resetSettings : null,
                      child: const Text('恢复默认时序')),
                const SizedBox(width: 5),
                FilledButton.tonalIcon(
                  onPressed: canEdit && c.hasUnsavedSettings && !c.busy
                      ? _saveSettings
                      : null,
                  icon: c.busy
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.save_outlined, size: 16),
                  label: const Text('保存'),
                ),
              ]);
          final stacked = changed > 0 ||
              constraints.maxWidth < 380 ||
              AppLayout.usesLargeText(context);
          if (stacked) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                status,
                Align(alignment: Alignment.centerRight, child: actions),
              ],
            );
          }
          return Row(children: [status, const Spacer(), actions]);
        }),
      ]),
    );
  }

  Widget _settingRow(String title, String description, String key, int value,
          {required bool allowZero,
          required bool enabled,
          String? valueLabel,
          List<TimeOption>? options}) =>
      InkWell(
        onTap: enabled
            ? () => _editSetting(key, title, value,
                allowZero: allowZero, options: options)
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(children: [
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(title,
                      style: TextStyle(
                          fontWeight: FontWeight.w500,
                          fontSize: 16,
                          color:
                              enabled ? Colors.white : MimiVentColors.muted)),
                  const SizedBox(height: 3),
                  Text(description,
                      style: const TextStyle(
                          color: MimiVentColors.muted, fontSize: 12)),
                ])),
            const SizedBox(width: 8),
            Text(valueLabel ?? DurationFormatter.label(value),
                style: TextStyle(
                    color: enabled ? MimiVentColors.mint : MimiVentColors.muted,
                    fontWeight: FontWeight.w500,
                    fontSize: 14)),
            const SizedBox(width: 3),
            const Icon(Icons.chevron_right,
                color: MimiVentColors.muted, size: 17),
          ]),
        ),
      );

  bool _canOperate(DeviceStatus status, bool mismatch,
          {required bool allowCooldown}) =>
      !mismatch &&
      !c.busy &&
      (allowCooldown || status.phase != 'startup_cooldown');

  Widget _connectionErrorBanner() {
    final error = c.lastError?.toLowerCase() ?? '';
    final pendingNasControl = c.hasPendingNasMqttRequest;
    final nasMqttControl = c.nasMqttActive;
    final connectionLost = error.contains('not connected') ||
        error.contains('蓝牙未连接') ||
        error.contains('连接已断开');
    final title = pendingNasControl
        ? 'MQTT 网关控制待确认'
        : nasMqttControl
            ? 'MQTT 网关控制失败'
            : connectionLost
                ? '蓝牙连接已断开'
                : c.connected
                    ? '设备操作失败'
                    : '设备连接失败';
    final ageMs = c.pendingNasMqttRequestAgeMs;
    final agePrefix = c.pendingNasMqttRequestAgeEstimated ? '至少已等待' : '已等待';
    final ageText = ageMs == null
        ? '等待时长未知'
        : ageMs < 60000
            ? '$agePrefix ${ageMs ~/ 1000} 秒'
            : '$agePrefix ${ageMs ~/ 60000} 分 ${(ageMs % 60000) ~/ 1000} 秒';
    final detail = pendingNasControl
        ? '上一条控制结果尚未核实（$ageText）。本次新命令未发送；请核对设备状态后再结束确认。'
        : nasMqttControl
            ? c.lastError ?? 'MQTT 网关控制未完成，请检查网关和设备状态。'
            : connectionLost
                ? '本次操作未执行，请重新连接设备。'
                : c.connected
                    ? '设备未能完成这次操作，请检查连接后重试。'
                    : '没有连接成功，请确认设备通电且蓝牙可用。';

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: const Color(0xFF2E2020),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MimiVentColors.red.withOpacity(.2)),
      ),
      child: Row(
        children: [
          Icon(
              (pendingNasControl || nasMqttControl)
                  ? Icons.cloud_sync_outlined
                  : Icons.bluetooth_disabled_rounded,
              color: MimiVentColors.red,
              size: 19),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    style: const TextStyle(
                        color: MimiVentColors.red,
                        fontSize: 12,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(detail,
                    style: const TextStyle(
                        color: MimiVentColors.muted,
                        fontSize: 10,
                        height: 1.25)),
              ],
            ),
          ),
          const SizedBox(width: 6),
          OutlinedButton(
            onPressed: c.busy || _reconnectInProgress
                ? null
                : (pendingNasControl || nasMqttControl)
                    ? _openNasControlRecovery
                    : _showReconnectChoices,
            style: OutlinedButton.styleFrom(
              foregroundColor: MimiVentColors.red,
              side: BorderSide(color: MimiVentColors.red.withOpacity(.45)),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            child: _reconnectInProgress
                ? const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    pendingNasControl
                        ? '处理确认'
                        : nasMqttControl
                            ? '查看网关'
                            : '重新连接',
                    style: const TextStyle(
                        fontSize: 10, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}
