/// 待办 → 系统日历（iOS EventKit）。
///
/// 只在用户点卡片上的日历按钮时写入，App 不会自动往日历里塞东西。
/// 写入权限只申请「写」，不读用户已有日程。
library;

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';

enum CalendarAddStatus {
  /// 已写进日历
  added,

  /// 用户拒绝了日历权限
  denied,

  /// 系统里没有可写的日历
  noCalendar,

  /// 写入过程报错
  failed,

  /// 非 iOS，不提供这个功能
  unsupported,
}

class SystemCalendar {
  SystemCalendar._();

  static const _channel = MethodChannel('voicebrain/calendar');

  static Future<CalendarAddStatus> addTodo({
    required String title,
    String notes = '',
    DateTime? start,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.iOS) {
      return CalendarAddStatus.unsupported;
    }
    try {
      final result = await _channel.invokeMethod<String>('addEvent', {
        'title': title,
        if (notes.isNotEmpty) 'notes': notes,
        if (start != null) 'startMs': start.millisecondsSinceEpoch,
      });
      switch (result) {
        case 'added':
          return CalendarAddStatus.added;
        case 'denied':
          return CalendarAddStatus.denied;
        case 'no_calendar':
          return CalendarAddStatus.noCalendar;
        default:
          return CalendarAddStatus.failed;
      }
    } catch (_) {
      return CalendarAddStatus.failed;
    }
  }
}
