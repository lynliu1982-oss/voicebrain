import 'app_database.dart';

/// 一条待办。
class TodoItem {
  const TodoItem({
    required this.id,
    required this.title,
    required this.done,
    this.dueAt,
    this.recordingId,
    this.location = '',
  });

  final int id;
  final String title;
  final bool done;
  final DateTime? dueAt;
  final int? recordingId;

  /// 纪要里提到的地点，没有就是空串
  final String location;

  factory TodoItem.fromRow(Map<String, Object?> m) {
    final due = m['due_at'] as int?;
    return TodoItem(
      id: (m['id'] as int?) ?? 0,
      title: (m['title'] as String?) ?? '',
      done: ((m['done'] as int?) ?? 0) == 1,
      dueAt: due == null ? null : DateTime.fromMillisecondsSinceEpoch(due),
      recordingId: m['recording_id'] as int?,
      location: (m['location'] as String?) ?? '',
    );
  }

  /// 时间标签：有日期显示「2026-11-19 18:00」，没有就空串
  String get dueLabel {
    final d = dueAt;
    if (d == null) return '';
    final mm = d.month.toString().padLeft(2, '0');
    final dd = d.day.toString().padLeft(2, '0');
    final hh = d.hour.toString().padLeft(2, '0');
    final mi = d.minute.toString().padLeft(2, '0');
    return '${d.year}-$mm-$dd $hh:$mi';
  }

  /// 卡片上显示的时间：没有就写 None
  String get timeText => dueLabel.isEmpty ? 'No time' : dueLabel;

  /// 卡片上显示的地点：没有就写 None
  String get placeText => location.trim().isEmpty ? 'No place' : location.trim();
}

class TodoRepository {
  TodoRepository({AppDatabase? db}) : _db = db ?? AppDatabase.instance;

  final AppDatabase _db;

  Future<List<TodoItem>> all() async {
    final rows = await _db.todos();
    return rows.map(TodoItem.fromRow).toList();
  }

  Future<int> add({
    required String title,
    DateTime? dueAt,
    int? recordingId,
    String location = '',
  }) {
    return _db.insertTodo(
      title: title,
      dueAt: dueAt,
      recordingId: recordingId,
      location: location,
    );
  }

  Future<void> setDone(int id, bool done) => _db.setTodoDone(id, done);

  /// 改标题 / 时间 / 地点（时间传 null 表示清空）
  Future<void> update(
    int id, {
    required String title,
    DateTime? dueAt,
    String location = '',
  }) {
    return _db.updateTodo(id, title: title, dueAt: dueAt, location: location);
  }

  Future<void> remove(int id) => _db.deleteTodo(id);

  Future<int> pendingCount() => _db.pendingTodoCount();
}
