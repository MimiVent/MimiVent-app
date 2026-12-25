/// 固件声明稳定版下限。同版本候选包尚未达到正式版要求。
int? compareAppToMinimum(String current, String minimum) {
  final app = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)(-rc\.[0-9]+)?(?:\+[0-9]+)?$')
      .firstMatch(current.trim());
  final required = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)(?:\+[0-9]+)?$')
      .firstMatch(minimum.trim());
  if (app == null || required == null) return null;
  for (var i = 1; i <= 3; i++) {
    final a = int.tryParse(app[i]!);
    final b = int.tryParse(required[i]!);
    if (a == null || b == null) return null;
    if (a != b) return a.compareTo(b);
  }
  return app[4] == null ? 0 : -1;
}
