import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mimivent_app/ble/ble_wifi_session.dart';

class _Link {
  final session = BleWifiSession();
  bool connected = true;
  int bonds = 0, notifications = 0, subscriptions = 0;
  Future<void> prepare(
          {Future<void>? waitBond,
          Future<void>? waitNotify,
          bool failBond = false,
          bool failNotify = false}) =>
      session.prepare(
        checkCurrent: () {
          if (!connected) throw StateError('连接已断开');
        },
        bond: () async {
          bonds++;
          if (failBond) throw StateError('配对失败');
          await waitBond;
        },
        enableNotifications: () async {
          notifications++;
          if (failNotify) throw StateError('订阅失败');
          await waitNotify;
        },
        subscribe: () {
          subscriptions++;
        },
      );
}

void main() {
  test('并发请求只配对和订阅一次，后续请求复用就绪状态', () async {
    final link = _Link();
    final wait = Completer<void>();
    final first = link.prepare(waitBond: wait.future);
    final second = link.prepare();
    expect(identical(first, second), isTrue);
    wait.complete();
    await Future.wait([first, second]);
    await link.prepare();
    expect([link.bonds, link.notifications, link.subscriptions], [1, 1, 1]);
  });
  for (final bond in [true, false]) {
    test('配对或订阅失败后仅重试未完成的步骤（配对失败 $bond）', () async {
      final link = _Link();
      await expectLater(
          link.prepare(failBond: bond, failNotify: !bond), throwsStateError);
      await link.prepare();
      expect([link.bonds, link.notifications, link.subscriptions],
          bond ? [2, 1, 1] : [1, 2, 1]);
    });
    test('断线前的${bond ? "配对" : "订阅"}回包不影响新连接', () async {
      final old = _Link();
      final wait = Completer<void>();
      final pending = old.prepare(
          waitBond: bond ? wait.future : null,
          waitNotify: bond ? null : wait.future);
      await Future<void>.delayed(Duration.zero);
      expect(old.bonds, 1);
      expect(old.notifications, bond ? 0 : 1);
      old.connected = false;
      final fresh = _Link();
      await fresh.prepare();
      wait.complete();
      await expectLater(pending, throwsStateError);
      expect(old.notifications, bond ? 0 : 1);
      expect(old.subscriptions, 0);
      expect(
          [fresh.bonds, fresh.notifications, fresh.subscriptions], [1, 1, 1]);
    });
  }
}
