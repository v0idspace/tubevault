import 'package:intl/intl.dart';

class Formatters {
  Formatters._();

  static final _compact = NumberFormat.compact();
  static final _date = DateFormat.yMMMd();

  static String compactNumber(int n) => _compact.format(n);

  static String shortDate(DateTime? dt) => dt == null ? '—' : _date.format(dt.toLocal());

  static String durationFromSeconds(int totalSeconds) {
    if (totalSeconds <= 0) return '';
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static int parseIsoDuration(String iso) {
    if (iso.isEmpty) return 0;
    final match =
        RegExp(r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$').firstMatch(iso);
    if (match == null) return 0;
    final d = int.tryParse(match.group(1) ?? '') ?? 0;
    final h = int.tryParse(match.group(2) ?? '') ?? 0;
    final m = int.tryParse(match.group(3) ?? '') ?? 0;
    final s = int.tryParse(match.group(4) ?? '') ?? 0;
    return d * 86400 + h * 3600 + m * 60 + s;
  }

  static String fileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static String relativeTime(DateTime? dt) {
    if (dt == null) return 'Never';
    final diff = DateTime.now().toUtc().difference(dt.toUtc());
    if (diff.inSeconds < 60) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return shortDate(dt);
  }
}
