import '../l10n/l10n.dart';

/// Human-readable numbers for the interface.
class Format {
  static String bytes(num value) {
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var v = value.toDouble();
    var unit = 0;
    while (v >= 1024 && unit < units.length - 1) {
      v /= 1024;
      unit++;
    }
    if (unit == 0) return '${v.round()} B';
    final digits = v < 10 ? 2 : (v < 100 ? 1 : 0);
    return '${v.toStringAsFixed(digits)} ${units[unit]}';
  }

  static String speed(num bytesPerSecond) => '${bytes(bytesPerSecond)}/s';

  /// "1:05:09" or "5:09".
  static String duration(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60).toString().padLeft(hours > 0 ? 2 : 1, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  /// "3 min ago", "yesterday", "12 Nov".
  static String relative(DateTime date) {
    final diff = DateTime.now().difference(date);
    if (diff.inSeconds < 60) return tr('just now');
    if (diff.inMinutes < 60) return tr('{0} min ago', [diff.inMinutes]);
    if (diff.inHours < 24) return tr('{0} h ago', [diff.inHours]);
    if (diff.inDays == 1) return tr('yesterday');
    if (diff.inDays < 7) return tr('{0} days ago', [diff.inDays]);
    return day(date);
  }

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static const _faMonths = ['ژانویه', 'فوریه', 'مارس', 'آوریل', 'مه', 'ژوئن', 'ژوئیه', 'اوت', 'سپتامبر', 'اکتبر', 'نوامبر', 'دسامبر'];

  /// "12 Nov 2026".
  static String day(DateTime date) {
    final d = date.toLocal();
    return '${d.day} ${(isPersian ? _faMonths : _months)[d.month - 1]} ${d.year}';
  }

  /// "in 12 days", "expired".
  static String until(DateTime date) {
    final diff = date.difference(DateTime.now());
    if (diff.isNegative) return tr('expired');
    if (diff.inDays >= 1) return diff.inDays == 1 ? tr('in {0} day', [1]) : tr('in {0} days', [diff.inDays]);
    if (diff.inHours >= 1) return tr('in {0} h', [diff.inHours]);
    return tr('in {0} min', [diff.inMinutes]);
  }

  static String clock(DateTime date) {
    final d = date.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }
}
