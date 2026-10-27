import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'asr_service.dart';
import 'conversation_setup.dart';
import 'onboarding.dart';
import 'recording_page.dart';
import 'settings_page.dart';
import 'transcript_store.dart';

/// Home: conversation history grouped by date, with search, rename, share
/// and delete; the FAB starts a new conversation via the setup page.
class HistoryPage extends StatefulWidget {
  final AsrService asr;
  const HistoryPage({super.key, required this.asr});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final TranscriptStore _store = TranscriptStore();
  final TextEditingController _searchCtrl = TextEditingController();
  List<ConversationEntry> _entries = [];
  bool _loading = true;
  bool _searching = false;
  // Batch mode: multi-select cards, then share or delete them at once.
  bool _selecting = false;
  final Set<String> _selected = {};

  @override
  void initState() {
    super.initState();
    _reload();
    _maybeOnboarding();
  }

  Future<void> _reload() async {
    final list = await _store.list();
    if (mounted) {
      setState(() {
        _entries = list;
        _loading = false;
      });
    }
  }

  void _maybeOnboarding() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || prefs.containsKey(OnboardingPage.donePref)) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => OnboardingPage(asr: widget.asr)),
      );
      _reload();
    });
  }

  List<ConversationEntry> get _filtered {
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return _entries;
    return _entries
        .where((e) =>
            e.title.toLowerCase().contains(q) ||
            e.content.toLowerCase().contains(q))
        .toList();
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) _searchCtrl.clear();
    });
  }

  // ── Batch mode ──

  bool get _allSelected =>
      _filtered.isNotEmpty && _filtered.every((e) => _selected.contains(e.path));

  void _toggleSelecting() {
    setState(() {
      _selecting = !_selecting;
      _selected.clear();
      if (_selecting) {
        _searching = false; // one appbar mode at a time
        _searchCtrl.clear();
      }
    });
  }

  void _exitSelecting() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_allSelected) {
        _selected.clear();
      } else {
        _selected..clear()..addAll(_filtered.map((e) => e.path));
      }
    });
  }

  void _toggleSelected(String path) {
    setState(() {
      if (!_selected.remove(path)) _selected.add(path);
    });
  }

  void _batchShare() {
    if (_selected.isEmpty) return;
    final files = [
      for (final e in _filtered)
        if (_selected.contains(e.path)) XFile(e.path),
    ];
    SharePlus.instance
        .share(ShareParams(files: files, text: '${files.length} 個對話'));
  }

  Future<void> _batchDelete() async {
    final n = _selected.length;
    if (n == 0) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('刪除 $n 個對話？'),
        content: const Text('將從裝置移除，無法復原。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('刪除')),
        ],
      ),
    );
    if (ok != true) return;
    for (final path in List.of(_selected)) {
      _store.delete(path);
    }
    _exitSelecting();
    _reload();
  }

  Future<bool> _confirmDelete(ConversationEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('刪除這次對話？'),
        content: Text('「${e.title}」將從裝置移除，無法復原。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('刪除')),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _delete(ConversationEntry e) async {
    if (!await _confirmDelete(e)) return;
    _store.delete(e.path);
    _reload();
  }

  Future<void> _rename(ConversationEntry e) async {
    final ctrl = TextEditingController(text: e.title);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重新命名'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(context, ctrl.text),
              child: const Text('儲存')),
        ],
      ),
    );
    if (name == null) return;
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed == e.title) return;
    try {
      _store.rename(e.path, trimmed);
      _reload();
    } on ArgumentError {
      // Blank name after sanitizing — keep the old title.
    }
  }

  void _share(ConversationEntry e) {
    SharePlus.instance.share(
        ShareParams(files: [XFile(e.path)], text: e.title));
  }

  String _bucketLabel(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    if (diff <= 0) return '今天';
    if (diff == 1) return '昨天';
    if (diff < 7) return '本週';
    return '更早';
  }

  String _relativeDate(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    final hhmm =
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (diff <= 0) return '今天 $hhmm';
    if (diff == 1) return '昨天 $hhmm';
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final entries = _filtered;
    return Scaffold(
      appBar: _selecting
          ? AppBar(
              leading: IconButton(
                icon: const Icon(Icons.close),
                tooltip: '退出多選',
                onPressed: _exitSelecting,
              ),
              title: Text('已選 ${_selected.length}'),
              actions: [
                IconButton(
                  icon: Icon(_allSelected ? Icons.deselect : Icons.select_all),
                  tooltip: _allSelected ? '取消全選' : '全選',
                  onPressed: _toggleSelectAll,
                ),
                const SizedBox(width: 8),
              ],
            )
          : AppBar(
              title: _searching
                  ? TextField(
                      controller: _searchCtrl,
                      autofocus: true,
                      decoration: const InputDecoration(
                          hintText: '搜尋對話', border: InputBorder.none),
                      onChanged: (_) => setState(() {}),
                    )
                  : const Text('對話記錄'),
              actions: [
                IconButton(
                  icon:
                      Icon(_searching ? Icons.close : Icons.search_outlined),
                  tooltip: '搜尋',
                  onPressed: _toggleSearch,
                ),
                IconButton(
                  icon: const Icon(Icons.checklist),
                  tooltip: '選取',
                  onPressed: _toggleSelecting,
                ),
                IconButton(
                  icon: const Icon(Icons.settings_outlined),
                  tooltip: '設定',
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => SettingsPage(asr: widget.asr)),
                    );
                  },
                ),
                const SizedBox(width: 8),
              ],
            ),
      body: Column(
        children: [
          // Model / punctuation download progress, always visible from home.
          ListenableBuilder(
            listenable: widget.asr,
            builder: (context, _) {
              final downloads = widget.asr.downloads.values.toList();
              if (downloads.isEmpty) return const SizedBox.shrink();
              final p = downloads.first;
              return LinearProgressIndicator(
                  value: p.fraction <= 0 ? null : p.fraction);
            },
          ),
          Expanded(child: _buildList(entries)),
        ],
      ),
      bottomNavigationBar: _selecting
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Row(children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _selected.isEmpty ? null : _batchShare,
                      icon: const Icon(Icons.share_outlined),
                      label: Text('分享（${_selected.length}）'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor:
                            Theme.of(context).colorScheme.errorContainer,
                        foregroundColor:
                            Theme.of(context).colorScheme.onErrorContainer,
                      ),
                      onPressed: _selected.isEmpty ? null : _batchDelete,
                      icon: const Icon(Icons.delete_outline),
                      label: Text('刪除（${_selected.length}）'),
                    ),
                  ),
                ]),
              ),
            )
          : null,
      floatingActionButton: _selecting
          ? null
          : FloatingActionButton.extended(
        onPressed: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(
                builder: (_) => ConversationSetupPage(asr: widget.asr)),
          );
          _reload(); // a new conversation may have been recorded
        },
        icon: const Icon(Icons.mic_rounded),
        label: const Text('新增對話'),
      ),
    );
  }

  Widget _buildList(List<ConversationEntry> entries) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_entries.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.graphic_eq_rounded, size: 56, color: Colors.grey),
            SizedBox(height: 12),
            Text('還沒有對話紀錄', style: TextStyle(color: Colors.grey)),
            SizedBox(height: 4),
            Text('按右下角「新增對話」開始',
                style: TextStyle(color: Colors.grey, fontSize: 13)),
          ],
        ),
      );
    }
    if (entries.isEmpty) {
      return Center(
        child: Text('找不到符合「${_searchCtrl.text.trim()}」的對話',
            style: const TextStyle(color: Colors.grey)),
      );
    }
    final children = <Widget>[];
    var lastBucket = '';
    for (final e in entries) {
      final bucket = _bucketLabel(e.modified);
      if (bucket != lastBucket) {
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(
            bucket,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              letterSpacing: 1,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ));
        lastBucket = bucket;
      }
      children.add(_entryCard(e));
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 88),
      children: children,
    );
  }

  Widget _entryCard(ConversationEntry e) {
    final scheme = Theme.of(context).colorScheme;
    final chars = e.content.replaceAll('\n', '').length;
    final firstLine =
        e.content.trim().isEmpty ? '' : e.content.trim().split('\n').first;
    final preview = firstLine.length > 60
        ? '${firstLine.substring(0, 60)}…'
        : firstLine;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                e.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
            if (!_selecting)
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert, size: 20),
                tooltip: '更多',
                onSelected: (v) {
                  if (v == 'rename') _rename(e);
                  if (v == 'share') _share(e);
                  if (v == 'delete') _delete(e);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'rename',
                    child: ListTile(
                      leading: Icon(Icons.edit_outlined),
                      title: Text('重新命名'),
                      contentPadding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  PopupMenuItem(
                    value: 'share',
                    child: ListTile(
                      leading: Icon(Icons.share_outlined),
                      title: Text('分享'),
                      contentPadding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                      leading: Icon(Icons.delete_outline),
                      title: Text('刪除'),
                      contentPadding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
          ],
        ),
        if (preview.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            preview,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          '$chars 字 · ${_relativeDate(e.modified)}',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Dismissible(
        key: ValueKey(e.path),
        // Swipe-to-delete conflicts with selection taps — disabled in batch mode.
        direction: _selecting
            ? DismissDirection.none
            : DismissDirection.endToStart,
        background: Container(
          color: scheme.errorContainer,
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 24),
          child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
        ),
        confirmDismiss: (_) =>
            _selecting ? Future.value(false) : _confirmDelete(e),
        onDismissed: (_) {
          _store.delete(e.path);
          _reload();
        },
        child: Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          color: _selected.contains(e.path) ? scheme.secondaryContainer : null,
          child: InkWell(
            onTap: _selecting
                ? () => _toggleSelected(e.path)
                : () async {
                    // Open for editing + continued recording (same file).
                    await Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => TranscriptScreen(
                        asr: widget.asr,
                        initialPath: e.path,
                        initialTitle: e.title,
                      ),
                    ));
                    _reload(); // refresh preview / word count on return
                  },
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: _selecting
                  ? Row(children: [
                      Checkbox(
                        value: _selected.contains(e.path),
                        onChanged: (_) => _toggleSelected(e.path),
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: body),
                    ])
                  : body,
            ),
          ),
        ),
      ),
    );
  }
}
