import 'package:flutter_test/flutter_test.dart';
import 'package:mimivent_app/features/statistics/presentation/statistics_page.dart';

void main() {
  final start = DateTime(2026, 12, 24, 13);
  final from = start.millisecondsSinceEpoch ~/ 1000;
  test('13 点时段在 8/51、16/51 尚未覆盖，24/51 已找到更早记录', () {
    final events = List.generate(24, (i) => {'time': from + (20 - i) * 60});
    for (final count in [8, 16, 24]) {
      expect(
          intervalNeedsPage({
            'events': events.take(count).toList(),
            'eventsTotal': 51,
            'eventsHasMore': true
          }, start),
          count < 24);
    }
  });
  test('未加载与空页分开处理，回拨时继续查找', () {
    expect(intervalNeedsPage({}, start), isTrue);
    expect(intervalNeedsPage({'events': [], 'eventsHasMore': false}, start),
        isFalse);
    expect(
        intervalNeedsPage({
          'events': [
            {'time': from - 60}
          ],
          'eventsHasMore': true,
          'detail': {'timeUntrusted': true}
        }, start),
        isTrue);
  });
}
