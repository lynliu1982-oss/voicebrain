/// 音频文件存储。
///
/// 审批表验收项：**录音中强制关 App，重开后音频还在**。
///
/// 实现思路：
/// 1. 录音一开始就创建文件，录音库每采一段就写进这个文件（边录边写）。
/// 2. 文件名用「开始录音的时间戳」，这样即使 App 被杀、数据库没来得及写，
///    我们也能通过扫描文件夹 + 时间戳把孤儿音频找回来。
/// 3. App 重启时扫描音频文件夹，发现文件存在但数据库里没有记录，
///    就补一条记录（状态=待转写），音频不丢。
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class AudioStore {
  AudioStore._();

  static final AudioStore instance = AudioStore._();

  Directory? _dir;

  /// 音频文件夹：App 私有目录下的 recordings/
  Future<Directory> get dir async {
    if (_dir != null) return _dir!;
    final base = await getApplicationDocumentsDirectory();
    final d = Directory(p.join(base.path, 'recordings'));
    if (!await d.exists()) {
      await d.create(recursive: true);
    }
    _dir = d;
    return d;
  }

  /// 新录音的文件名：以开始时刻的毫秒时间戳命名。
  static String newFileName(DateTime startedAt) {
    return 'rec_${startedAt.millisecondsSinceEpoch}.m4a';
  }

  Future<String> fullPath(String fileName) async {
    final d = await dir;
    return p.join(d.path, fileName);
  }

  Future<bool> exists(String fileName) async {
    final path = await fullPath(fileName);
    return File(path).exists();
  }

  Future<int> sizeOf(String fileName) async {
    final path = await fullPath(fileName);
    final f = File(path);
    if (!await f.exists()) return 0;
    return f.length();
  }

  Future<void> delete(String fileName) async {
    final path = await fullPath(fileName);
    final f = File(path);
    if (await f.exists()) await f.delete();
  }

  /// 扫描音频文件夹，返回所有音频文件名。
  ///
  /// 用于 App 启动时找回"文件在、数据库没有"的孤儿录音。
  Future<List<String>> listAllFileNames() async {
    final d = await dir;
    final files = await d.list().toList();
    return files
        .whereType<File>()
        .map((f) => p.basename(f.path))
        .where((n) => n.startsWith('rec_'))
        .toList();
  }

  /// 从文件名解析出开始录音的时间（文件名里带毫秒时间戳）。
  ///
  /// 解析失败返回 null。
  static DateTime? startedAtFromFileName(String fileName) {
    final m = RegExp(r'^rec_(\d+)\.').firstMatch(fileName);
    if (m == null) return null;
    final ms = int.tryParse(m.group(1)!);
    if (ms == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }
}
