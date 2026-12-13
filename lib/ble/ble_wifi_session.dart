/// 每次蓝牙连接独立持有一个实例。多个请求共享配对和通知订阅，业务命令仍各自排队。
class BleWifiSession {
  Future<void>? _ready;
  bool _bonded = false;

  Future<void> prepare({
    required void Function() checkCurrent,
    required Future<void> Function() bond,
    required Future<void> Function() enableNotifications,
    required void Function() subscribe,
  }) {
    checkCurrent();
    return _ready ??= Future<void>.microtask(() async {
      try {
        checkCurrent();
        if (!_bonded) {
          await bond();
          checkCurrent();
          _bonded = true;
        }
        await enableNotifications();
        checkCurrent();
        subscribe();
      } catch (_) {
        // 配对成功但订阅失败时，只重试订阅。
        _ready = null;
        rethrow;
      }
    });
  }
}
