/// 全局状态：录音列表。
///
/// 用最轻的方式（ChangeNotifier）管理列表刷新，
/// 避免引入过重的架构。任何改动后调 [reload] 即可刷新界面。
library;

import 'package:flutter/foundation.dart';

import '../data/recording.dart';
import '../data/recording_repository.dart';

class RecordingListModel extends ChangeNotifier {
  RecordingListModel({RecordingRepository? repo})
      : _repo = repo ?? RecordingRepository();

  final RecordingRepository _repo;

  List<Recording> _items = [];
  bool _loading = true;

  List<Recording> get items => _items;
  bool get loading => _loading;
  bool get isEmpty => !_loading && _items.isEmpty;

  /// 从数据库重新读列表
  Future<void> reload() async {
    _loading = true;
    notifyListeners();
    try {
      _items = await _repo.listAll();
    } catch (e) {
      debugPrint('读取列表失败: $e');
      _items = [];
    }
    _loading = false;
    notifyListeners();
  }

  /// App 启动时的初始化：先找回孤儿音频，再读列表
  Future<void> bootstrap() async {
    await _repo.recoverOrphanAudio();
    await reload();
  }

  RecordingRepository get repository => _repo;
}
