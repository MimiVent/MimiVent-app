import 'package:flutter_test/flutter_test.dart';
import 'package:mimivent_app/shared/app_version.dart';

void main() {
  test('候选 App 可以连接要求较早稳定版的设备', () {
    expect(compareAppToMinimum('0.7.3-rc.3', '0.7.1'), greaterThan(0));
    expect(compareAppToMinimum('0.7.3-rc.4+14', '0.7.3'), lessThan(0));
    expect(compareAppToMinimum('0.7.2+13', '0.7.2'), 0);
    expect(compareAppToMinimum('0.7.2', '0.7.3'), lessThan(0));
    expect(compareAppToMinimum('0.7.bad', '0.7.1'), isNull);
  });
}
