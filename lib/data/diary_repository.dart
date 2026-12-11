import '../i18n/strings.dart';
import 'app_database.dart';

/// 一篇日记（按天一条）。
class DiaryEntry {
  const DiaryEntry({
    required this.id,
    required this.day,
    required this.title,
    required this.content,
    required this.sourceCount,
    required this.writes,
    required this.createdAt,
  });

  final int id;

  /// 'YYYY-MM-DD'
  final String day;
  final String title;
  final String content;

  /// 这篇日记用了几条录音
  final int sourceCount;

  /// 这一天已经写了几次（上限 3 次，后写覆盖前写）
  final int writes;
  final DateTime createdAt;

  factory DiaryEntry.fromRow(Map<String, Object?> m) {
    return DiaryEntry(
      id: (m['id'] as int?) ?? 0,
      day: (m['day'] as String?) ?? '',
      title: (m['title'] as String?) ?? '',
      content: (m['content'] as String?) ?? '',
      sourceCount: (m['source_count'] as int?) ?? 0,
      writes: (m['writes'] as int?) ?? 0,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (m['created_at'] as int?) ?? 0,
      ),
    );
  }

  /// 2026-11-18 → Nov 18, 2026
  String get dayLabel {
    final months = [
      tr('Jan'), tr('Feb'), tr('Mar'), tr('Apr'), tr('May'), tr('Jun'),
      tr('Jul'), tr('Aug'), tr('Sep'), tr('Oct'), tr('Nov'), tr('Dec'),
    ];
    final parts = day.split('-');
    if (parts.length != 3) return day;
    final y = parts[0];
    final m = int.tryParse(parts[1]) ?? 1;
    final d = int.tryParse(parts[2]) ?? 1;
    return trArgs('{0} {1}, {2}', [months[(m - 1).clamp(0, 11)], '$d', y]);
  }

  /// 星期几（英文缩写）
  String get weekdayLabel {
    final d = DateTime.tryParse(day);
    if (d == null) return '';
    final names = [
      tr('Mon'), tr('Tue'), tr('Wed'), tr('Thu'),
      tr('Fri'), tr('Sat'), tr('Sun')
    ];
    return names[(d.weekday - 1).clamp(0, 6)];
  }
}

class DiaryRepository {
  DiaryRepository({AppDatabase? db}) : _db = db ?? AppDatabase.instance;

  final AppDatabase _db;

  Future<List<DiaryEntry>> all() async {
    final rows = await _db.diaryEntries();
    return rows.map(DiaryEntry.fromRow).toList();
  }

  Future<DiaryEntry?> forDay(String day) async {
    final row = await _db.diaryForDay(day);
    return row == null ? null : DiaryEntry.fromRow(row);
  }

  Future<void> save({
    required String day,
    required String title,
    required String content,
    required int sourceCount,
    required int writes,
  }) {
    return _db.saveDiary(
      day: day,
      title: title,
      content: content,
      sourceCount: sourceCount,
      writes: writes,
    );
  }

  Future<void> remove(int id) => _db.deleteDiary(id);

  Future<void> update({
    required int id,
    required String title,
    required String content,
  }) {
    return _db.updateDiary(id: id, title: title, content: content);
  }
}
