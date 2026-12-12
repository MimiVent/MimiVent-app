part of 'dashboard_page.dart';

extension _DashboardControls on _DashboardPageState {
  Widget _statusHero(DeviceStatus status) {
    final stale = c.nasMqttActive && c.nasStateStale;
    final on = status.fan && !stale;
    final accent = stale
        ? MimiVentColors.muted
        : on
            ? MimiVentColors.amber
            : MimiVentColors.mint;
    final timed =
        const {'timed_on', 'timed_off', 'force_test'}.contains(status.mode);
    final countdown = timed ||
        const {'startup_cooldown', 'clear_confirm', 'exhausting'}
            .contains(status.phase);
    final title = switch ((status.mode, status.phase)) {
      (_, 'startup_cooldown') => '启动等待',
      ('lock_off', _) => '持续关闭',
      ('timed_off', _) => '临时暂停',
      ('force_test', _) => '强制排风',
      ('timed_on', _) => '临时排风',
      (_, 'clear_confirm') => '确认离开中',
      (_, 'occupied') => '检测到活动',
      (_, 'exhausting') => '自动排风',
      _ => on ? '风机运行中' : '风机待机',
    };
    final detail = switch ((status.mode, status.phase)) {
      (_, 'startup_cooldown') => '结束后恢复自动感应',
      ('lock_off', _) => '选「自动感应」恢复运行',
      ('timed_off', _) => '结束后恢复自动感应',
      ('force_test', _) => '本次忽略活动感应',
      ('timed_on', _) => '检测到活动时暂停',
      (_, 'clear_confirm') => '确认离开后开始排风',
      (_, 'occupied') => '风机已停，等待离开',
      (_, 'exhausting') => '检测到活动时暂停',
      _ => '离开后排风 ${DurationFormatter.label(status.autoExhaustMs)}',
    };
    return _countdownBuilder(() {
      final remaining = c.displayRemainingMs;
      final duration = timed ? status.durationMs : status.phaseDurationMs;
      final progress = !stale && countdown && duration > 0
          ? (remaining / duration).clamp(0.0, 1.0).toDouble()
          : 0.0;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 4),
            child: Row(children: [
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(
                        stale
                            ? '设备数据未更新'
                            : countdown
                                ? '$title · 剩余'
                                : status.mode == 'auto'
                                    ? '自动感应'
                                    : '手动控制',
                        style: TextStyle(
                            color: accent,
                            fontSize: 14,
                            fontWeight: FontWeight.w500)),
                    const SizedBox(height: 6),
                    FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                            stale
                                ? '等待同步'
                                : countdown
                                    ? DurationFormatter.clock(remaining)
                                    : title,
                            style: TextStyle(
                                fontSize: countdown && !stale ? 48 : 32,
                                height: 1.18,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  ui.FontFeature.tabularFigures()
                                ]))),
                    const SizedBox(height: 8),
                    Text(stale ? '当前风机状态未知' : detail,
                        style: const TextStyle(
                            color: MimiVentColors.muted, fontSize: 13)),
                  ])),
              const SizedBox(width: 14),
              ExcludeSemantics(
                  child: SizedBox.square(
                      dimension: 98,
                      child: Stack(alignment: Alignment.center, children: [
                        Positioned.fill(
                            child: CircularProgressIndicator(
                                value: progress,
                                backgroundColor: Colors.white.withOpacity(.09),
                                color: accent,
                                strokeWidth: 3)),
                        if (stale)
                          const Icon(Icons.sync_problem_outlined,
                              size: 32, color: MimiVentColors.muted)
                        else
                          FanStatusRotor(isRunning: on, size: 32),
                      ]))),
            ])),
        const Divider(height: 1, color: Colors.white12),
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 4),
            child: Wrap(
                spacing: 14,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(
                      stale
                          ? '感应状态未知'
                          : status.pir
                              ? '感应到活动'
                              : '未感应到活动',
                      style: TextStyle(
                          fontSize: 14,
                          color: !stale && status.pir
                              ? MimiVentColors.amber
                              : MimiVentColors.muted)),
                  Text(
                      stale
                          ? '风机状态未知'
                          : on
                              ? '已运行 ${DurationFormatter.clock(c.displayFanRunMs)}'
                              : status.mode == 'auto' && status.phase == 'armed'
                                  ? '离开确认 ${DurationFormatter.label(status.leaveConfirmMs)}'
                                  : '风机已停',
                      style: const TextStyle(
                          fontSize: 14,
                          fontFeatures: [ui.FontFeature.tabularFigures()])),
                ])),
        const Divider(height: 1, color: Colors.white12),
      ]);
    });
  }

  Widget _modeList([DeviceStatus? status, TimingSettings? settings]) {
    final ready = status != null && settings != null;
    final actions = [
      (
        ControlOperation.automatic,
        'auto',
        '自动感应',
        Icons.sensors_rounded,
        '离开后排风'
      ),
      (
        ControlOperation.exhaust,
        'timed_on',
        '临时排风',
        Icons.air_rounded,
        ready ? DurationFormatter.label(settings.manualExhaustMs) : ''
      ),
      (
        ControlOperation.pause,
        'timed_off',
        '临时暂停',
        Icons.pause_rounded,
        ready ? DurationFormatter.label(settings.pauseMs) : ''
      ),
      (
        ControlOperation.forceExhaust,
        'force_test',
        '强制排风',
        Icons.science_outlined,
        ready
            ? '忽略感应 · ${DurationFormatter.label(settings.manualExhaustMs)}'
            : ''
      ),
      (
        ControlOperation.persistentOff,
        'lock_off',
        '持续关闭',
        Icons.power_settings_new_rounded,
        '需手动恢复'
      ),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final item in actions)
        _modeRow(item.$1, item.$3, item.$4, ready ? item.$5 : '',
            selected: ready &&
                !(c.nasMqttActive && c.nasStateStale) &&
                status.mode == item.$2,
            enabled: !ready ||
                _canOperate(status, !c.profileMatches,
                    allowCooldown: item.$1 == ControlOperation.forceExhaust ||
                        item.$1 == ControlOperation.persistentOff)),
    ]);
  }

  Widget _modeRow(
      ControlOperation operation, String title, IconData icon, String detail,
      {required bool selected, required bool enabled}) {
    final color = !enabled
        ? Colors.white38
        : selected
            ? MimiVentColors.mint
            : Colors.white;
    return Semantics(
        button: true,
        selected: selected,
        enabled: enabled,
        child: Material(
            color: Colors.transparent,
            child: InkWell(
                onTap: enabled ? () => _runAction(operation) : null,
                child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 10),
                        child: Row(children: [
                          Icon(icon, size: 21, color: color),
                          const SizedBox(width: 13),
                          Expanded(
                              child: Wrap(
                                  spacing: 10,
                                  runSpacing: 3,
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                Text(title,
                                    style: TextStyle(
                                        fontSize: 16,
                                        color: color,
                                        fontWeight: selected
                                            ? FontWeight.w600
                                            : FontWeight.w400)),
                                if (detail.isNotEmpty)
                                  Text(detail,
                                      style: TextStyle(
                                          fontSize: 13,
                                          color: enabled
                                              ? MimiVentColors.muted
                                              : Colors.white38)),
                              ])),
                          const SizedBox(width: 10),
                          SizedBox(
                              width: 20,
                              child: selected
                                  ? Icon(Icons.check_rounded,
                                      size: 20, color: color)
                                  : null),
                        ]))))));
  }

  Widget _todaySummary() {
    final data = c.statisticsFor('today');
    final updated = c.statisticsCacheUpdatedAtFor('today');
    final runtime = data?['runtimeSeconds'];
    final count = data?['activityCount'];
    final available = !(c.nasMqttActive && c.nasStateStale) &&
        updated != null &&
        DateUtils.isSameDay(updated, DateTime.now()) &&
        !c.statisticsIsCachedFor('today') &&
        !c.statisticsFailedFor('today') &&
        data?['timeSynced'] == true &&
        runtime is int &&
        runtime >= 0 &&
        count is int &&
        count >= 0;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      title: Text(available ? '今日排风记录' : '查看排风记录'),
      subtitle: available
          ? Text(
              '截至 ${updated.hour.toString().padLeft(2, '0')}:${updated.minute.toString().padLeft(2, '0')}   活动 $count 次 · 排风 ${DurationFormatter.label(runtime * 1000)}')
          : null,
      trailing: const Icon(Icons.chevron_right),
      onTap: _showStatistics,
    );
  }
}
