/// 首页 —— 录音列表。
///
/// 按设计稿 `01-home.png`：
/// - 顶部小标题 Second Brain + 大标题 Recordings
/// - 搜索框 = Ask AI 入口（原右上角 Ask AI 按钮已去掉）
///   占位文字 Ask me anything；打字就地搜录音，按回车把这句问给 AI
/// - 列表里点时间就地改时间，不用进详情页
/// - RECENT / N RECORDINGS
/// - 录音卡片：标题 / Transcribed 状态 / 时间 / 预览句 / 时长
/// - **红色大麦克风按钮**（居中偏下），点了立刻开始录音，不弹确认
library;

import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart' hide Text;
import '../../../i18n/ttext.dart';

import '../../data/recording.dart';
import '../../data/subscription_service.dart';
import '../../i18n/lang.dart';
import '../../i18n/strings.dart';
import '../../state/recording_list_model.dart';
import '../ai/ai_brain_page.dart';
import '../detail/recording_detail_page.dart';
import '../detail/tag_manage_sheet.dart';
import '../detail/tag_sheet.dart';
import '../diary/diary_page.dart';
import '../onboarding/mic_badge.dart';
import '../paywall/ai_gate.dart';
import '../recorder/recording_page.dart';
import '../recorder/speech_asset_service.dart';
import '../settings/settings_page.dart';
import '../todo/todo_page.dart';
import 'hold_to_talk.dart';

const _ink = Color(0xFF1D1D1B);
const _muted = Color(0xFF8A8A85);
const _cream = Color(0xFFF6F4EF);
const _red = Color(0xFFC0563A);
const _green = Color(0xFF2E6B5E);

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final RecordingListModel _model;
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();

  /// 用户要求（v66）：点搜索框不再把底部红麦切成语音转文字，
  /// 红麦始终是「点一下开始录音」。
  bool _searching = false; // ignore: prefer_final_fields

  /// 当前选中的标签筛选（第 23 条），null = 全部
  String? _activeTag;

  /// 第 26 条：用户定义的标签（默认「工作」「生活」）
  List<String> _tagDefs = const [];

  /// 搜索框里的关键词（本地匹配标题/正文，空 = 全部显示）
  String _query = '';

  // ---- 第 34 条：列表分页（一屏 20 条，滑到底再加载 20 条）----
  static const int _pageSize = 20;
  int _shownCount = _pageSize;
  final _listScroll = ScrollController();

  late final HoldToTalk _holdTalk;
  String? _talkState;
  Timer? _talkTimer;
  int _talkSeconds = 0;

  /// 右上角是否显示订阅标签（付费用户不显示）
  bool _isPro = false;

  @override
  void initState() {
    super.initState();
    _model = RecordingListModel();
    _holdTalk = HoldToTalk(
      onText: (text) {
        if (!mounted) return;
        _searchCtrl.text = text;
        _searchCtrl.selection =
            TextSelection.collapsed(offset: text.length);
        setState(() {});
      },
      onState: (s) {
        if (!mounted) return;
        setState(() => _talkState = s);
        _talkTimer?.cancel();
        if (s == 'listening') {
          _talkSeconds = 0;
          _talkTimer = Timer.periodic(const Duration(seconds: 1), (_) {
            if (mounted) setState(() => _talkSeconds++);
          });
        } else {
          _talkTimer?.cancel();
          // 错误提示 2 秒后自动消失
          if (s != null && s != 'converting') {
            Future.delayed(const Duration(seconds: 2), () {
              if (mounted && _talkState == s) {
                setState(() => _talkState = null);
              }
            });
          }
        }
      },
    );
    _model.bootstrap();
    _loadTagDefs();
    _loadPro();
    AppLangStore.current.addListener(_onLangChanged);
    // 冷启动就判定离线语音识别包装没装；没装立刻后台下，别等到按录音那一刻
    unawaited(SpeechAssetService.instance.start());
  }

  /// 是否已付费：决定右上角订阅标签显不显示（付费用户不显示）
  Future<void> _loadPro() async {
    final s = await SubscriptionService.instance.status();
    if (!mounted) return;
    if (_isPro == (s == PlanStatus.pro)) return;
    setState(() => _isPro = s == PlanStatus.pro);
  }

  /// 语言变了：整个界面重建（文字 + 识别语言都跟着换）
  void _onLangChanged() {
    if (mounted) setState(() {});
  }

  /// 右上角语言入口：默认跟随系统，也可以自选 8 种主流语言
  Future<void> _openLanguage() async {
    final picked = await showModalBottomSheet<AppLang>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final cur = AppLangStore.current.value;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    tr('Language'),
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    _langTile(ctx, AppLang.system, cur, tr('Follow system')),
                    for (final l in AppLang.values)
                      if (l != AppLang.system)
                        _langTile(ctx, l, cur, l.nativeName),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (picked == null) return;
    await AppLangStore.set(picked);
  }

  Widget _langTile(
      BuildContext ctx, AppLang lang, AppLang current, String label) {
    final selected = lang == current;
    return ListTile(
      title: Text(label),
      trailing: selected
          ? const Icon(Icons.check_rounded, color: Color(0xFF2E8B66))
          : null,
      onTap: () => Navigator.of(ctx).pop(lang),
    );
  }


  /// 左上角 logo 暗门：连点 7 下（每下间隔 1.2 秒内）进设置页
  int _logoTaps = 0;
  DateTime? _lastLogoTap;

  void _onLogoTap() {
    final now = DateTime.now();
    final last = _lastLogoTap;
    if (last != null &&
        now.difference(last) > const Duration(milliseconds: 1200)) {
      _logoTaps = 0;
    }
    _lastLogoTap = now;
    _logoTaps++;
    if (_logoTaps >= 7) {
      _logoTaps = 0;
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
      );
    }
  }

  /// 缺陷表里用户明确要求：不要自动无限下拉，底部给一个 More 按钮，
  /// 点一下再放 20 条出来（一次全铺出来会把手机卡死）。
  void _loadMore() {
    if (_shownCount >= _visible.length) return;
    setState(() => _shownCount += _pageSize);
  }

  /// 筛选条件变了，回到第一页
  void _resetPaging() {
    _shownCount = _pageSize;
    if (_listScroll.hasClients) {
      _listScroll.jumpTo(0);
    }
  }

  /// 红麦被按下：始终进录音页开始录音
  Future<void> _onMicDown() async {
    await _openRecorder();
  }

  /// 红麦松手：录音模式下不需要处理
  Future<void> _onMicUp() async {}

  @override
  void dispose() {
    AppLangStore.current.removeListener(_onLangChanged);
    _talkTimer?.cancel();
    _holdTalk.dispose();
    _searchFocus.dispose();
    _searchCtrl.dispose();
    _listScroll.dispose();
    _model.dispose();
    super.dispose();
  }

  /// 点麦克风 → 直接进录音页并立刻开始录，不弹任何确认
  ///
  /// 唯一例外：离线语音识别包还没装好。这时候进录音页只会白录一段空音频，
  /// 所以先弹进度框挡住，装完才放行。
  Future<void> _openRecorder() async {
    final ready = await SpeechAssetService.instance.ensureReadyForRecording(
      context,
    );
    if (!ready || !mounted) return;

    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const RecordingPage(autoStart: true),
      ),
    );
    if (created == true) {
      await _model.reload();
    }
  }

  Future<void> _openDetail(Recording r) async {
    if (r.id == null) return;
    // 进笔记前记住列表停在哪，回来要回到同一个位置
    final savedOffset = _listScroll.hasClients ? _listScroll.offset : 0.0;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RecordingDetailPage(recordingId: r.id!),
      ),
    );
    await _model.reload();
    if (!mounted) return;
    await _restoreScroll(savedOffset);
  }

  /// 回到之前的位置。
  /// reload 期间列表会短暂变成 loading 占位，滚动范围缩水，
  /// 所以这里等几帧、等条目重新铺完再跳回去，并夹在最大范围内。
  Future<void> _restoreScroll(double offset) async {
    for (var attempt = 0; attempt < 4; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      if (!mounted || !_listScroll.hasClients) return;
      final max = _listScroll.position.maxScrollExtent;
      final target = offset <= max ? offset : max;
      if ((_listScroll.offset - target).abs() > 1) {
        _listScroll.jumpTo(target);
      }
      if ((_listScroll.offset - target).abs() <= 1) return;
    }
  }

  Future<void> _openAsk({String? question}) async {
    // 试用结束 / 额度用尽：直接弹付费页，不再进 AI 页
    final ok = await ensureAiAccess(context);
    if (!mounted) return;
    if (!ok) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AiBrainPage(initialQuestion: question),
      ),
    );
  }

  /// 第 33 条：卡片右滑或点最右边的删除按钮 → 删这条录音。
  ///
  /// 删除前确认一次，避免滑动误删（音频和文字都不可恢复）。
  Future<bool> _confirmDelete(Recording r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Delete this note?')),
        content: Text(tr('The audio file and text will both be deleted. This cannot be undone.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr('Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('Delete')),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _deleteRecording(Recording r) async {
    if (!await _confirmDelete(r)) return;
    await _deleteNow(r);
  }

  Future<void> _deleteNow(Recording r) async {
    await _model.repository.delete(r);
    await _model.reload();
    if (mounted) setState(() {});
  }

  /// 第 26 条：点卡片标题后面的标签，选这条录音的标签
  Future<void> _editTags(Recording r) async {
    final id = r.id;
    if (id == null) return;

    // 可选标签 = 用户定义的标签（默认「工作」「生活」）+ 这条已有的
    final pool = <String>{..._tagDefs, ...r.tags}.toList();

    final picked = await showTagSheet(
      context,
      current: r.tags,
      allTags: pool,
    );
    if (picked == null || !mounted) return;

    await _model.repository.updateTags(id, picked);
    await _model.reload();
    if (mounted) setState(() {});
  }

  List<Recording> get _visible {
    var list = _model.items;
    // 先按选中的标签过滤（第 23 条）
    if (_activeTag != null) {
      list = list.where((r) => r.tags.contains(_activeTag)).toList();
    }
    // 再按搜索框里的关键词做本地匹配（标题 / 纪要 / 转写稿）
    final q = _query.toLowerCase();
    if (q.isNotEmpty) {
      list = list
          .where((r) =>
              r.title.toLowerCase().contains(q) ||
              r.text.toLowerCase().contains(q) ||
              (r.summary ?? '').toLowerCase().contains(q))
          .toList();
    }
    return list;
  }

  /// 所有出现过的标签（第 23 条）+ 用户定义的标签（第 26 条）
  List<String> get _allTags {
    final set = <String>{};
    // 第 26 条：先把「工作」「生活」这类定义好的标签放前面
    set.addAll(_tagDefs);
    for (final r in _model.items) {
      set.addAll(r.tags);
    }
    return set.toList();
  }

  /// 首页顶部的标签筛选条（第 26 条：默认两个 + 右边「+」可增删）
  Widget _buildTagFilter() {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 20),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(tr('All')),
                    selected: _activeTag == null,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _activeTag = null),
                  ),
                ),
                ..._allTags.map(
                  (t) => Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(t),
                      selected: _activeTag == t,
                      visualDensity: VisualDensity.compact,
                      onSelected: (on) => setState(() {
                        _activeTag = on ? t : null;
                        _resetPaging();
                      }),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // 第 26 条：右边「+」，点开可以加标签、删标签
          IconButton(
            tooltip: tr('Manage tags'),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add, size: 20, color: _muted),
            onPressed: _manageTags,
          ),
          const SizedBox(width: 10),
        ],
      ),
    );
  }

  /// 第 26 条：打开标签管理，改动后重新读一次
  ///
  /// 第 31 条：删掉的标签首页还在 → 因为内存里的录音还带着旧标签。
  /// 所以除了重读标签定义，还要把列表从数据库重新拉一遍。
  Future<void> _manageTags() async {
    final changed = await showTagManageSheet(context);
    if (changed != true) return;
    await _model.reload();
    if (!mounted) return;
    await _loadTagDefs();
    if (mounted) setState(() {});
  }

  /// 第 26 条：从数据库读用户定义的标签（默认含「工作」「生活」）
  Future<void> _loadTagDefs() async {
    try {
      final list = await _model.repository.tagDefs();
      if (!mounted) return;
      setState(() {
        _tagDefs = list;
        // 选中的标签被删掉了就回到「全部」
        if (_activeTag != null && !_allTags.contains(_activeTag)) {
          _activeTag = null;
        }
      });
    } catch (e) {
      debugPrint('Failed to load tags: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _model,
      builder: (context, _) {
        final items = _visible;
        return Scaffold(
          backgroundColor: _cream,
          body: SafeArea(
            bottom: false,
            child: Stack(
              children: [
                CustomScrollView(
                  controller: _listScroll,
                  slivers: [
                    // 顶部
                    SliverToBoxAdapter(child: _buildHeader()),

                    // 标签筛选栏（第 23 条：分类管理）
                    if (!_model.loading && _allTags.isNotEmpty)
                      SliverToBoxAdapter(child: _buildTagFilter()),

                    // 搜索笔记（标签下面一行，只在本地匹配标题/正文）
                    if (!_model.loading)
                      SliverToBoxAdapter(child: _buildSearchBar()),

                    // 列表标题
                    if (!_model.loading && items.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(24, 8, 24, 10),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                tr('RECENT'),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.2,
                                  color: _muted,
                                ),
                              ),
                              Text(
                                items.length == 1
                                    ? trArgs('{0} RECORDING', [items.length])
                                    : trArgs('{0} RECORDINGS', [items.length]),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.2,
                                  color: _muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                    if (_model.loading)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (items.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _EmptyState(
                          searching: _query.isNotEmpty,
                          onRecord: _onMicDown,
                        ),
                      )
                    else
                      // 第 34 条：只铺当前已加载的这么多条，滑到底再补 20 条
                      SliverList.builder(
                        itemCount:
                            items.length < _shownCount
                                ? items.length
                                : _shownCount,
                        itemBuilder: (context, i) {
                          final r = items[i];
                          return _RecordingCard(
                            recording: r,
                            onTap: () => _openDetail(r),
                            onTapTag: () => _editTags(r),
                            onDelete: () => _deleteRecording(r),
                            onConfirmDelete: () => _confirmDelete(r),
                            onDeleted: () => _deleteNow(r),
                          );
                        },
                      ),

                    // 还有没加载的：底部给一个 More 按钮，点了再加载 20 条
                    if (!_model.loading && items.length > _shownCount)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                          child: SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              onPressed: _loadMore,
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(
                                    color: Color(0xFFD8D3C7)),
                                foregroundColor: _ink,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                              ),
                              child: Text(
                                trArgs('More ({0} left)', [items.length - _shownCount]),
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),

                    // 给底部麦克风留空间
                    const SliverToBoxAdapter(child: SizedBox(height: 140)),
                  ],
                ),

                // 红色大麦克风
                // 搜索框聚焦时自动变成「按住说话」，否则是「录音」
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 28,
                  child: Center(
                    child: _MicButton(
                      onDown: _onMicDown,
                      onUp: _onMicUp,
                      speechMode: _searching,
                    ),
                  ),
                ),

                // 按住说话时的提示条
                if (_talkState != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 130,
                    child: Center(
                      child: HoldToTalkOverlay(
                        state: _talkState,
                        seconds: _talkSeconds,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 标签下面那行「搜索笔记」：只做本地匹配，不触发 AI
  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFFCFBF8),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE6E2D8)),
        ),
        child: TextField(
          controller: _searchCtrl,
          focusNode: _searchFocus,
          textInputAction: TextInputAction.search,
          onChanged: (v) => setState(() {
            _query = v.trim();
            _resetPaging();
          }),
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
          style: const TextStyle(fontSize: 15),
          decoration: InputDecoration(
            hintText: tr('Search notes'),
            hintStyle: const TextStyle(fontSize: 15, color: _muted),
            prefixIcon: const Icon(Icons.search, size: 19, color: _muted),
            border: InputBorder.none,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // 左上角 logo：连点 7 下进设置页（暗门，界面上不显示齿轮）
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _onLogoTap,
                child: const AppIconLogo(size: 72),
              ),
              const SizedBox(width: 12),
              const SoundWaveBars(height: 26),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Voice your second brain',
                  maxLines: 2,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: _muted,
                  ),
                ),
              ),
              // 右上角竖排：语言入口 → 订阅方案标签
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GestureDetector(
                      onTap: _openLanguage,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F4F2),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: const Color(0xFFD9E2DC)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.language_rounded,
                                size: 14, color: Color(0xFF2E6B5E)),
                            const SizedBox(width: 4),
                            Text(
                              AppLangStore.current.value == AppLang.system
                                  ? resolveEffectiveLang().nativeName
                                  : AppLangStore.current.value.nativeName,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF2E6B5E),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!_isPro) ...[
                      const SizedBox(height: 6),
                      GestureDetector(
                        onTap: () async {
                          await showPaywall(context);
                          // 回来后再看一次订阅状态，买成功就把标签收掉
                          await Future<void>.delayed(
                              const Duration(milliseconds: 800));
                          await _loadPro();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF7EFD8),
                            borderRadius: BorderRadius.circular(999),
                            border:
                                Border.all(color: const Color(0xFFE3C97E)),
                          ),
                          child: Text(
                            tr('Subscribe'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF8A6A1F),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Ask AI 单独占一行（绿底白字，整行通栏）
          _EntryTile(
            label: tr('Ask AI'),
            icon: Icons.auto_awesome,
            colors: const [_green, Color(0xFF2C8A68)],
            filled: true,
            center: true,
            height: 52,
            iconColor: const Color(0xFFF2C96B),
            onTap: _openAsk,
          ),
          const SizedBox(height: 8),

          // 下面一行两个等宽按钮：待办 + 日记（都不填色，右侧小箭头）
          Row(
            children: [
              Expanded(
                child: _EntryTile(
                  label: tr('To-dos'),
                  icon: Icons.checklist_rounded,
                  colors: const [Color(0xFF2E8B66), Color(0xFF5FBF90)],
                  showChevron: true,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const TodoPage()),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _EntryTile(
                  label: tr('Diary'),
                  icon: Icons.auto_stories_rounded,
                  colors: const [Color(0xFFD9A13B), Color(0xFFF2C96B)],
                  showChevron: true,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DiaryPage()),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 10),
          const Divider(height: 1, thickness: 1, color: Color(0xFFE6E2D8)),
          const SizedBox(height: 6),

          // 版本号位置改为每周 AI 剩余次数：只认服务器返回值，
          // 没返回就显示未返回值，本地不编 0（版本号挪到设置页看）
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              const _QuotaBadge(),
              const SizedBox(width: 10),
            ],
          ),
        ],
      ),
    );
  }
}

/// 红色大麦克风
///
/// [speechMode] 为 true 时表示「按住说话」模式（搜索框聚焦中）：
/// - 图标换成话筒+声波
/// - 按下开始听、松手出文字（不跳页、不弹面板）
class _MicButton extends StatelessWidget {
  const _MicButton({
    required this.onDown,
    required this.onUp,
    this.speechMode = false,
  });

  final VoidCallback onDown;
  final VoidCallback onUp;
  final bool speechMode;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      // 录音模式：点一下进录音页
      onTap: speechMode ? null : onDown,
      // 按住说话模式：按下开始，松手结束
      onTapDown: speechMode ? (_) => onDown() : null,
      onTapUp: speechMode ? (_) => onUp() : null,
      onTapCancel: speechMode ? () => onUp() : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _red,
              boxShadow: [
                BoxShadow(
                  color: _red.withValues(alpha: 0.35),
                  blurRadius: 20,
                  spreadRadius: 2,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Icon(
              speechMode ? Icons.keyboard_voice : Icons.mic,
              size: 40,
              color: Colors.white,
            ),
          ),
          if (speechMode) ...[
            const SizedBox(height: 6),
            Text(
              tr('Hold to talk'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _muted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RecordingCard extends StatelessWidget {
  const _RecordingCard({
    required this.recording,
    required this.onTap,
    required this.onTapTag,
    required this.onDelete,
    required this.onConfirmDelete,
    required this.onDeleted,
  });

  final Recording recording;
  final VoidCallback onTap;

  /// 第 26 条：点标题后面的标签，选标签
  final VoidCallback onTapTag;

  /// 第 33 条：最右边的删除按钮
  final VoidCallback onDelete;

  /// 第 33 条：右滑删除前的确认
  final Future<bool> Function() onConfirmDelete;

  /// 第 33 条：确认后真正删除
  final VoidCallback onDeleted;

  @override
  Widget build(BuildContext context) {
    final preview = recording.text.trim().replaceAll(RegExp(r'\s+'), ' ');

    return Dismissible(
      key: ValueKey('rec-${recording.id}'),
      // 第 33 条：右滑删除（滑一下露出整块红底，松手前先确认）
      direction: DismissDirection.startToEnd,
      confirmDismiss: (_) => onConfirmDelete(),
      onDismissed: (_) => onDeleted(),
      background: Container(
        margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: _red.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            Icon(Icons.delete_outline, size: 18, color: _red),
            SizedBox(width: 6),
            Text(
              tr('Delete'),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: _red,
              ),
            ),
          ],
        ),
      ),
      child: Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFCFBF8),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFEDEAE2)),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        recording.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: _ink,
                        ),
                      ),
                    ),
                    // 第 26 条：标题右边必须有标签，没打标签就显示「+ 标签」
                    InkWell(
                      onTap: onTapTag,
                      borderRadius: BorderRadius.circular(20),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 2, vertical: 3),
                        child: recording.tags.isEmpty
                            ? Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                      color: const Color(0xFFD8D3C7)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.add,
                                        size: 11, color: _muted),
                                    SizedBox(width: 2),
                                    Text(
                                      tr('Tags'),
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: _muted,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : Wrap(
                                spacing: 4,
                                children: recording.tags
                                    .take(2)
                                    .map(
                                      (t) => Container(
                                        padding: const EdgeInsets
                                            .symmetric(
                                            horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFEAF0ED),
                                          borderRadius:
                                              BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          t,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: _green,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      recording.durationLabel,
                      style: const TextStyle(
                        fontSize: 14,
                        color: _muted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    _StatusChip(status: recording.status),
                    // 第 30 条：时间不可点、放到这一行最右边
                    const Spacer(),
                    Text(
                      _timeLabel(recording.recordedAt),
                      style: const TextStyle(
                        fontSize: 13,
                        color: _muted,
                      ),
                    ),
                    // 第 33 条：最右边一个删除按钮
                    IconButton(
                      onPressed: onDelete,
                      icon: const Icon(Icons.delete_outline,
                          size: 18, color: _muted),
                      tooltip: tr('Delete'),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints(minWidth: 30, minHeight: 30),
                    ),
                  ],
                ),
                if (preview.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    '…$preview',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      color: _muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }

  static String _timeLabel(DateTime t) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(t.year, t.month, t.day);
    final diff = today.difference(day).inDays;

    String hhmm() {
      final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
      final m = t.minute.toString().padLeft(2, '0');
      final ap = t.hour < 12 ? tr('AM') : tr('PM');
      return '$h:$m $ap';
    }

    if (diff == 0) return '${tr('Today')} ${hhmm()}';
    if (diff == 1) return '${tr('Yesterday')} ${hhmm()}';
    final months = [
      tr('Jan'), tr('Feb'), tr('Mar'), tr('Apr'), tr('May'), tr('Jun'),
      tr('Jul'), tr('Aug'), tr('Sep'), tr('Oct'), tr('Nov'), tr('Dec')
    ];
    return trArgs('{0} {1} {2}', [months[t.month - 1], '${t.day}', hhmm()]);
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});
  final TranscribeStatus status;

  @override
  Widget build(BuildContext context) {
    late final String label;
    late final Color bg;
    late final Color fg;
    late final IconData? icon;

    switch (status) {
      case TranscribeStatus.done:
        label = tr('Transcribed');
        bg = const Color(0xFFDCEAE4);
        fg = _green;
        icon = Icons.check;
      case TranscribeStatus.running:
        label = tr('Transcribing…');
        bg = const Color(0xFFF6E7D2);
        fg = const Color(0xFF9A6B2E);
        icon = null;
      case TranscribeStatus.pending:
        label = tr('Pending');
        bg = const Color(0xFFEDEAE2);
        fg = _muted;
        icon = null;
      case TranscribeStatus.failed:
        label = tr('No speech found');
        bg = const Color(0xFFEDEAE2);
        fg = _muted;
        icon = null;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 3),
          ],
          Text(
            tr(label),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.searching, required this.onRecord});

  final bool searching;
  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 40, 40, 160),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            searching ? Icons.search_off : Icons.mic_none,
            size: 64,
            color: const Color(0xFFD8D3C7),
          ),
          const SizedBox(height: 18),
          Text(
            searching ? tr('No matching recordings') : tr('Nothing here yet'),
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w600,
              color: _ink,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            searching
                ? tr('Try a different word')
                : tr('Tap the button and start talking.\nIt becomes text automatically.'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              height: 1.5,
              color: _muted,
            ),
          ),
          if (!searching) ...[
            const SizedBox(height: 24),
            TextButton.icon(
              onPressed: onRecord,
              icon: const Icon(Icons.mic, size: 18),
              label: Text(tr('Start recording')),
              style: TextButton.styleFrom(foregroundColor: _red),
            ),
          ],
        ],
      ),
    );
  }
}

/// 首页的次级入口（Ask AI / 待办 / 日记）：彩色渐变图标 + 文字。
/// [filled] 为 true 时是绿底白框的特殊态（Ask AI）。
class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.label,
    required this.icon,
    required this.colors,
    required this.onTap,
    this.filled = false,
    this.height = 46,
    this.center = false,
    this.showChevron = false,
    this.iconColor,
  });

  final String label;
  final IconData icon;
  final List<Color> colors;
  final VoidCallback onTap;
  final bool filled;

  final double height;

  /// 内容居中（Ask AI 通栏按钮用）
  final bool center;

  /// 右侧小箭头（To-dos / Diary 用）
  final bool showChevron;

  /// 图标色；不传为白色
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final fg = filled ? Colors.white : _ink;
    return Material(
      color: filled ? _green : const Color(0xFFFCFBF8),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: filled ? Colors.white : const Color(0xFFE6E2D8),
              width: filled ? 1.5 : 1,
            ),
          ),
          child: Row(
            mainAxisAlignment:
                center ? MainAxisAlignment.center : MainAxisAlignment.start,
            mainAxisSize: center ? MainAxisSize.max : MainAxisSize.max,
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: filled
                        ? [
                            Colors.white.withValues(alpha: 0.32),
                            Colors.white.withValues(alpha: 0.16),
                          ]
                        : colors,
                  ),
                ),
                child: Icon(icon, size: 15, color: iconColor ?? Colors.white),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ),
              if (showChevron) ...[
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right, size: 17, color: _muted),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 首页那行「本周 AI 剩余」。
///
/// 拿不到服务器数字时不再糊成「同步中」：先说卡在哪一步（没登记 / 403 /
/// 网络），点一下可以重查；开机时设备证明还没盖完章也会自动重试几次。
class _QuotaBadge extends StatefulWidget {
  const _QuotaBadge();

  @override
  State<_QuotaBadge> createState() => _QuotaBadgeState();
}

class _QuotaBadgeState extends State<_QuotaBadge> {
  String _text = tr('syncing…');
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    var line = '';
    for (var i = 0; i < 3; i++) {
      line = await SubscriptionService.instance.quotaLine();
      if (!line.contains('not synced')) break;
      // 刚开机设备证明可能还在上传，等 3 秒再问一次
      if (i < 2) await Future<void>.delayed(const Duration(seconds: 3));
      if (!mounted) return;
    }
    if (!mounted) return;
    setState(() {
      _text = line;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final style = const TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      color: _muted,
    );
    // 服务器给的是一整句英文（如 "94 left this week"）。只取数字，
    // 才能让每种语言自己拼句子，不会出现「本周剩余 AI: 94 left this week」这种中英混排。
    final n = RegExp(r'^\s*(\d+)').firstMatch(_text)?.group(1);
    final String line;
    if (_loading) {
      line = tr('AI remaining: checking…');
    } else if (n != null) {
      line = trArgs('AI remaining: {0}', [n]);
    } else {
      line = tr(_text);
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _loading ? null : _load,
      child: Text(
        line,
        style: style,
        textAlign: TextAlign.right,
      ),
    );
  }
}
