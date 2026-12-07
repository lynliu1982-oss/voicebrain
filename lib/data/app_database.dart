/// SQLite 数据库封装。
///
/// 表结构严格按审批表定的 8 个字段。
/// 用 sqflite（Flutter 里操作手机自带 SQLite 的常用库，不用另外装数据库）。
library;

import 'dart:async';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'recording.dart';

class AppDatabase {
  AppDatabase._();

  static final AppDatabase instance = AppDatabase._();

  static const _dbName = 'memory_voice.db';

  /// 数据库版本。
  /// v1 → v2：加 tags 列（第 23 条 分类管理）。
  /// v2 → v3：加 qa_history 表（第 22 条 问 AI 历史记录）。
  /// v3 → v4：加 tag_defs 表（第 26 条 自定义标签可增删）。
  /// v4 → v5：默认标签「工作/生活」改成英文 Work/Life（老库一并迁移）。
  /// v5 → v6：加 todos 表（AI 从纪要里甄别出的待办，勾选后进待办页）。
  /// v6 → v7：加 diary 表（每天把当天笔记交给模型，生成一篇日记）。
  /// v7 → v8：diary 加 writes 列（每天最多重写 3 次，后写覆盖前写）。
  /// v8 → v9：todos 加 location 列（纪要里提到的地点）。
  /// v9 → v10：加 llm_calls 表（每次调模型的 prompt / 返回 / 耗时 / 成败都留档）。
  static const _dbVersion = 10;

  static const tableRecordings = 'recordings';
  static const tableQaHistory = 'qa_history';
  static const tableTagDefs = 'tag_defs';
  static const tableTodos = 'todos';
  static const tableDiary = 'diary';
  static const tableLlmCalls = 'llm_calls';

  /// 第 26 条：默认自带两个标签
  static const defaultTags = ['Work', 'Life'];

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _open();
    return _db!;
  }

  Future<Database> _open() async {
    final dir = await getDatabasesPath();
    final path = p.join(dir, _dbName);
    return openDatabase(
      path,
      version: _dbVersion,
      onConfigure: (db) async {
        // 打开外键约束（以后加别的表会用上）
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE $tableRecordings (
            id              INTEGER PRIMARY KEY AUTOINCREMENT,
            audio_file_name TEXT    NOT NULL,
            text            TEXT    NOT NULL DEFAULT '',
            recorded_at     INTEGER NOT NULL,
            duration_ms     INTEGER NOT NULL DEFAULT 0,
            title           TEXT    NOT NULL,
            status          TEXT    NOT NULL DEFAULT 'pending',
            summary         TEXT,
            tags            TEXT    NOT NULL DEFAULT ''
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_recordings_recorded_at '
          'ON $tableRecordings(recorded_at DESC)',
        );
        await _createQaHistory(db);
        await _createTagDefs(db);
        await _createTodos(db);
        await _createDiary(db);
        await _createLlmCalls(db);
        // 新装用户也预置 Work / Life
        await _seedDefaultTags(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        // 老用户升级：只加列，不动已有数据（绝不删用户录音）
        // 注意：建表函数里后来补上的列（如 diary.writes、todos.location）已经随建表
        // 一起存在，若这里再 ALTER 一次会报 duplicate column name，导致整库打不开。
        // 所以统一用 _addColumnIfMissing 做幂等迁移。
        if (oldVersion < 2) {
          await _addColumnIfMissing(
            db,
            tableRecordings,
            'tags',
            "TEXT NOT NULL DEFAULT ''",
          );
        }
        if (oldVersion < 3) {
          await _createQaHistory(db);
        }
        if (oldVersion < 4) {
          await _createTagDefs(db);
          await _seedDefaultTags(db);
        }
        if (oldVersion < 5) {
          await _migrateDefaultTagsToEnglish(db);
          await _seedDefaultTags(db);
        }
        if (oldVersion < 6) {
          await _createTodos(db);
        }
        if (oldVersion < 7) {
          await _createDiary(db);
        }
        if (oldVersion < 8) {
          await _addColumnIfMissing(
            db,
            tableDiary,
            'writes',
            'INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 9) {
          await _addColumnIfMissing(
            db,
            tableTodos,
            'location',
            "TEXT NOT NULL DEFAULT ''",
          );
        }
        if (oldVersion < 10) {
          await _createLlmCalls(db);
        }
      },
    );
  }

  /// 幂等加列：表里没有这一列时才执行 ALTER，避免 duplicate column name。
  Future<void> _addColumnIfMissing(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    final info = await db.rawQuery('PRAGMA table_info($table)');
    final exists = info.any((row) => row['name'] == column);
    if (exists) return;
    await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
  }

  // ---------- 日记 ----------

  Future<void> _createDiary(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableDiary (
        id           INTEGER PRIMARY KEY AUTOINCREMENT,
        day          TEXT    NOT NULL UNIQUE,
        title        TEXT    NOT NULL DEFAULT '',
        content      TEXT    NOT NULL DEFAULT '',
        source_count INTEGER NOT NULL DEFAULT 0,
        writes       INTEGER NOT NULL DEFAULT 0,
        created_at   INTEGER NOT NULL
      )
    ''');
  }

  /// 按天写入/覆盖（同一天重新生成时替换内容，[writes] 记当天已写次数）
  Future<void> saveDiary({
    required String day,
    required String title,
    required String content,
    required int sourceCount,
    required int writes,
  }) async {
    final db = await database;
    await db.insert(
      tableDiary,
      {
        'day': day,
        'title': title,
        'content': content,
        'source_count': sourceCount,
        'writes': writes,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, Object?>>> diaryEntries({int limit = 120}) async {
    final db = await database;
    return db.query(
      tableDiary,
      orderBy: 'day DESC',
      limit: limit,
    );
  }

  Future<Map<String, Object?>?> diaryForDay(String day) async {
    final db = await database;
    final rows = await db.query(
      tableDiary,
      where: 'day = ?',
      whereArgs: [day],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// 用户手动改日记正文（不改当天已写次数）
  Future<void> updateDiary({
    required int id,
    required String title,
    required String content,
  }) async {
    final db = await database;
    await db.update(
      tableDiary,
      {'title': title, 'content': content},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteDiary(int id) async {
    final db = await database;
    await db.delete(tableDiary, where: 'id = ?', whereArgs: [id]);
  }

  /// 待办表：从 AI 纪要里甄别出来、用户勾选添加的事项。
  /// due_at 可为空（纪要里没提到时间）。
  Future<void> _createTodos(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableTodos (
        id           INTEGER PRIMARY KEY AUTOINCREMENT,
        recording_id INTEGER,
        title        TEXT    NOT NULL,
        due_at       INTEGER,
        location     TEXT    NOT NULL DEFAULT '',
        done         INTEGER NOT NULL DEFAULT 0,
        created_at   INTEGER NOT NULL
      )
    ''');
  }

  // ---------- 待办 ----------

  Future<int> insertTodo({
    required String title,
    int? recordingId,
    DateTime? dueAt,
    String location = '',
  }) async {
    final db = await database;
    return db.insert(tableTodos, {
      'recording_id': recordingId,
      'title': title,
      'due_at': dueAt?.millisecondsSinceEpoch,
      'location': location,
      'done': 0,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// 未完成在前（按时间近的优先，没时间的排后），已完成沉底。
  Future<List<Map<String, Object?>>> todos() async {
    final db = await database;
    return db.query(
      tableTodos,
      orderBy: 'done ASC, '
          'CASE WHEN due_at IS NULL THEN 1 ELSE 0 END ASC, '
          'due_at ASC, created_at DESC',
    );
  }

  Future<void> setTodoDone(int id, bool done) async {
    final db = await database;
    await db.update(
      tableTodos,
      {'done': done ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 改一条待办的标题 / 时间 / 地点（时间传 null = 清空）
  Future<void> updateTodo(
    int id, {
    required String title,
    DateTime? dueAt,
    String location = '',
  }) async {
    final db = await database;
    await db.update(
      tableTodos,
      {
        'title': title,
        'due_at': dueAt?.millisecondsSinceEpoch,
        'location': location,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteTodo(int id) async {    final db = await database;
    await db.delete(tableTodos, where: 'id = ?', whereArgs: [id]);
  }

  Future<int> pendingTodoCount() async {
    final db = await database;
    final rows = await db.query(
      tableTodos,
      columns: ['id'],
      where: 'done = 0',
    );
    return rows.length;
  }

  /// 第 26 条：标签定义表。用户可自己加、自己删。
  Future<void> _createTagDefs(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableTagDefs (
        name       TEXT    PRIMARY KEY,
        created_at INTEGER NOT NULL,
        built_in   INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  /// 第 26 条：预置 Work / Life 两个默认标签（已存在则跳过）
  Future<void> _seedDefaultTags(Database db) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final name in defaultTags) {
      await db.insert(
        tableTagDefs,
        {'name': name, 'created_at': now, 'built_in': 1},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  /// 老库里的中文默认标签改成英文（工作→Work、生活→Life）。
  /// 录音自带的标签串一起替换，用户自己加过的标签不动。
  Future<void> _migrateDefaultTagsToEnglish(Database db) async {
    const pairs = {'Work': 'Work', 'Life': 'Life'};
    for (final e in pairs.entries) {
      final oldRows = await db.query(
        tableTagDefs,
        where: 'name = ?',
        whereArgs: [e.key],
        limit: 1,
      );
      if (oldRows.isNotEmpty) {
        final newRows = await db.query(
          tableTagDefs,
          where: 'name = ?',
          whereArgs: [e.value],
          limit: 1,
        );
        if (newRows.isNotEmpty) {
          // 英文名已存在：直接去掉中文那条，避免主键冲突
          await db.delete(tableTagDefs, where: 'name = ?', whereArgs: [e.key]);
        } else {
          await db.update(
            tableTagDefs,
            {'name': e.value},
            where: 'name = ?',
            whereArgs: [e.key],
          );
        }
      }
      await db.rawUpdate(
        "UPDATE $tableRecordings SET tags = REPLACE(tags, ?, ?) "
        "WHERE tags LIKE ?",
        [e.key, e.value, '%${e.key}%'],
      );
    }
  }

  /// 问 AI 的历史记录表（第 22 条）。
  Future<void> _createQaHistory(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableQaHistory (
        id         INTEGER PRIMARY KEY AUTOINCREMENT,
        question   TEXT    NOT NULL,
        answer     TEXT    NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        not_found  INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_qa_created_at '
      'ON $tableQaHistory(created_at DESC)',
    );
  }

  // ---------- 增 ----------

  Future<int> insert(Recording r) async {
    final db = await database;
    return db.insert(tableRecordings, _toMap(r));
  }

  // ---------- 改 ----------

  Future<void> update(Recording r) async {
    if (r.id == null) return;
    final db = await database;
    await db.update(
      tableRecordings,
      _toMap(r),
      where: 'id = ?',
      whereArgs: [r.id],
    );
  }

  /// 只更新标题（详情页改标题时用，避免整行覆盖）
  Future<void> updateTitle(int id, String title) async {
    final db = await database;
    await db.update(
      tableRecordings,
      {'title': title},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 只更新转写结果
  Future<void> updateTranscription(
    int id,
    String text,
    TranscribeStatus status,
  ) async {
    final db = await database;
    await db.update(
      tableRecordings,
      {'text': text, 'status': status.dbValue},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 只更新纪要
  Future<void> updateSummary(int id, String? summary) async {
    final db = await database;
    await db.update(
      tableRecordings,
      {'summary': summary},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 只更新录制时间（首页列表就地改时间时用）
  Future<void> updateRecordedAt(int id, DateTime t) async {
    final db = await database;
    await db.update(
      tableRecordings,
      {'recorded_at': t.millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 只更新标签（第 23 条 分类管理）
  Future<void> updateTags(int id, List<String> tags) async {
    final db = await database;
    await db.update(
      tableRecordings,
      {'tags': tags.join(',')},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ---------- 标签定义（第 26 条：可自定义添加和删除） ----------

  /// 读全部标签：默认两个在前，其余按添加时间排
  Future<List<String>> tagDefs() async {
    final db = await database;
    final rows = await db.query(
      tableTagDefs,
      orderBy: 'built_in DESC, created_at ASC',
    );
    return rows.map((r) => (r['name'] as String?) ?? '').where((s) => s.isNotEmpty).toList();
  }

  /// 新增一个标签。已存在就什么都不做。
  Future<void> addTagDef(String name) async {
    final n = name.trim();
    if (n.isEmpty) return;
    final db = await database;
    await db.insert(
      tableTagDefs,
      {
        'name': n,
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'built_in': 0,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  /// 删除一个标签：标签定义删掉，同时把它从所有录音上摘掉
  /// （录音本身不动，录音绝不删）
  Future<void> removeTagDef(String name) async {
    final n = name.trim();
    if (n.isEmpty) return;
    final db = await database;
    await db.delete(tableTagDefs, where: 'name = ?', whereArgs: [n]);

    // 从录音的 tags 字段里摘掉它
    final rows = await db.query(tableRecordings, columns: ['id', 'tags']);
    for (final row in rows) {
      final raw = (row['tags'] as String?) ?? '';
      if (!raw.contains(n)) continue;
      final list = raw
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty && s != n)
          .toList();
      await db.update(
        tableRecordings,
        {'tags': list.join(',')},
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
  }

  // ---------- 问 AI 历史记录（第 22 条） ----------

  Future<int> insertQaHistory({
    required String question,
    required String answer,
    required bool notFound,
  }) async {
    final db = await database;
    return db.insert(tableQaHistory, {
      'question': question,
      'answer': answer,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'not_found': notFound ? 1 : 0,
    });
  }

  /// 按时间倒序取历史记录，最多 [limit] 条。
  Future<List<Map<String, Object?>>> qaHistory({int limit = 100}) async {
    final db = await database;
    return db.query(
      tableQaHistory,
      orderBy: 'created_at DESC',
      limit: limit,
    );
  }

  Future<void> deleteQaHistory(int id) async {
    final db = await database;
    await db.delete(tableQaHistory, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearQaHistory() async {
    final db = await database;
    await db.delete(tableQaHistory);
  }

  // ---------- 模型调用记录 ----------

  /// LLM 调用留档表（v10）。
  Future<void> _createLlmCalls(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableLlmCalls (
        id         INTEGER PRIMARY KEY AUTOINCREMENT,
        tag        TEXT    NOT NULL DEFAULT '',
        prompt     TEXT    NOT NULL DEFAULT '',
        response   TEXT    NOT NULL DEFAULT '',
        reasoning  TEXT    NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        elapsed_ms INTEGER NOT NULL DEFAULT 0,
        ok         INTEGER NOT NULL DEFAULT 1,
        status     INTEGER NOT NULL DEFAULT 0,
        error      TEXT    NOT NULL DEFAULT ''
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_llm_calls_created_at '
      'ON $tableLlmCalls(created_at DESC)',
    );
  }

  Future<int> insertLlmCall({
    required String tag,
    required String prompt,
    required String response,
    String reasoning = '',
    required int elapsedMs,
    required bool ok,
    int status = 0,
    String error = '',
  }) async {
    final db = await database;
    return db.insert(tableLlmCalls, {
      'tag': tag,
      'prompt': prompt,
      'response': response,
      'reasoning': reasoning,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'elapsed_ms': elapsedMs,
      'ok': ok ? 1 : 0,
      'status': status,
      'error': error,
    });
  }

  Future<List<Map<String, Object?>>> llmCalls({int limit = 200}) async {
    final db = await database;
    return db.query(
      tableLlmCalls,
      orderBy: 'created_at DESC',
      limit: limit,
    );
  }

  Future<void> deleteLlmCall(int id) async {
    final db = await database;
    await db.delete(tableLlmCalls, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearLlmCalls() async {
    final db = await database;
    await db.delete(tableLlmCalls);
  }

  // ---------- 查 ----------

  /// 按时间倒序取全部（首页列表）
  Future<List<Recording>> allDescending() async {
    final db = await database;
    final rows = await db.query(
      tableRecordings,
      orderBy: 'recorded_at DESC',
    );
    return rows.map(_fromMap).toList();
  }

  Future<Recording?> byId(int id) async {
    final db = await database;
    final rows = await db.query(
      tableRecordings,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _fromMap(rows.first);
  }

  /// 取所有已转写成功的记录，供本地检索用。
  Future<List<Recording>> allTranscribed() async {
    final db = await database;
    final rows = await db.query(
      tableRecordings,
      where: "status = ?",
      whereArgs: [TranscribeStatus.done.dbValue],
      orderBy: 'recorded_at DESC',
    );
    return rows.map(_fromMap).toList();
  }

  // ---------- 删 ----------

  Future<void> deleteById(int id) async {
    final db = await database;
    await db.delete(tableRecordings, where: 'id = ?', whereArgs: [id]);
  }

  // ---------- 映射 ----------

  Map<String, Object?> _toMap(Recording r) {
    return {
      if (r.id != null) 'id': r.id,
      'audio_file_name': r.audioFileName,
      'text': r.text,
      'recorded_at': r.recordedAt.millisecondsSinceEpoch,
      'duration_ms': r.durationMs,
      'title': r.title,
      'status': r.status.dbValue,
      'summary': r.summary,
      'tags': r.tags.join(','),
    };
  }

  Recording _fromMap(Map<String, Object?> m) {
    final rawTags = (m['tags'] as String?) ?? '';
    return Recording(
      id: m['id'] as int?,
      audioFileName: (m['audio_file_name'] as String?) ?? '',
      text: (m['text'] as String?) ?? '',
      recordedAt: DateTime.fromMillisecondsSinceEpoch(
        (m['recorded_at'] as int?) ?? 0,
      ),
      durationMs: (m['duration_ms'] as int?) ?? 0,
      title: (m['title'] as String?) ?? '',
      status: TranscribeStatus.fromDb(m['status'] as String?),
      summary: m['summary'] as String?,
      tags: rawTags.isEmpty
          ? const []
          : rawTags.split(',').where((s) => s.trim().isNotEmpty).toList(),
    );
  }
}
