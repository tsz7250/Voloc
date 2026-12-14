import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'asr_service.dart';
import 'conversation_setup.dart';
import 'conversation_tasks.dart';
import 'l10n/app_localizations.dart';
import 'onboarding.dart';
import 'recording_page.dart';
import 'settings_page.dart';
import 'transcript_store.dart';
import 'ui_common.dart';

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
  late final ConversationTasks _tasks;
  int _reloadVersion = 0;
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
    _tasks = ConversationTasks.forService(widget.asr);
    _tasks.addListener(_onTasksChanged);
    _reload();
    _maybeOnboarding();
  }

  Future<void> _reload() async {
    final version = ++_reloadVersion;
    final list = await _store.list();
    if (mounted && version == _reloadVersion) {
      setState(() {
        _entries = list;
        _loading = false;
      });
    }
  }

  void _onTasksChanged() {
    _selected.removeWhere(_tasks.isBusy);
    _reload();
  }

  @override
  void dispose() {
    _tasks.removeListener(_onTasksChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _maybeOnboarding() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || prefs.containsKey(OnboardingPage.donePref)) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => OnboardingPage(asr: widget.asr)),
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
      _selected.isNotEmpty && _filtered
          .where((e) => !_tasks.isBusy(e.path))
          .every((e) => _selected.contains(e.path));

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
        _selected..clear()..addAll(_filtered.where((e) => !_tasks.isBusy(e.path))
              .map((e) => e.path));
      }
    });
  }

  void _toggleSelected(String path) {
    if (_tasks.isBusy(path)) return;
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
    SharePlus.instance.share(ShareParams(
        files: files,
        text: AppLocalizations.of(context)!.sharedCount(files.length),
        sharePositionOrigin: shareOrigin(context)));
  }

  void _batchExport() {
    if (_selected.isEmpty) return;
    showExportSheet(context, items: [
      for (final e in _filtered)
        if (_selected.contains(e.path))
          (title: e.title, txtPath: e.path, modified: e.modified),
    ]);
  }

  Future<void> _batchDelete() async {
    final n = _selected.length;
    if (n == 0) return;
    final l10n = AppLocalizations.of(context)!;
    final ok = await showConfirmDialog(
      context: context,
      title: l10n.deleteManyTitle(n),
      body: l10n.deleteManyBody,
      confirmLabel: l10n.delete,
      cancelLabel: l10n.cancel,
      destructive: true,
    );
    if (!ok) return;
    for (final path in List.of(_selected)) {
      if (_tasks.isBusy(path)) continue;
      _store.delete(path);
      _tasks.forget(path);
    }
    _exitSelecting();
    _reload();
  }

  Future<bool> _confirmDelete(ConversationEntry e) async {
    if (_tasks.isBusy(e.path)) return false;
    final l10n = AppLocalizations.of(context)!;
    return showConfirmDialog(
      context: context,
      title: l10n.deleteOneTitle,
      body: l10n.deleteOneBody(e.title),
      confirmLabel: l10n.delete,
      cancelLabel: l10n.cancel,
      destructive: true,
    );
  }

  Future<void> _delete(ConversationEntry e) async {
    if (!await _confirmDelete(e)) return;
    if (_tasks.isBusy(e.path)) return;
    _store.delete(e.path);
    _tasks.forget(e.path);
    _reload();
  }

  Future<void> _rename(ConversationEntry e) async {
    if (_tasks.isBusy(e.path)) return;
    final l10n = AppLocalizations.of(context)!;
    final ctrl = TextEditingController(text: e.title);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.rename),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.cancel)),
          TextButton(
              onPressed: () => Navigator.pop(context, ctrl.text),
              child: Text(l10n.save)),
        ],
      ),
    );
    if (name == null || _tasks.isBusy(e.path)) return;
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed == e.title) return;
    try {
      _store.rename(e.path, trimmed);
      _tasks.forget(e.path);
      _reload();
    } on ArgumentError {
      // Blank name after sanitizing — keep the old title.
    }
  }

  String _bucketLabel(DateTime d) {
    final l10n = AppLocalizations.of(context)!;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    if (diff <= 0) return l10n.today;
    if (diff == 1) return l10n.yesterday;
    if (diff < 7) return l10n.thisWeek;
    return l10n.earlier;
  }

  String _relativeDate(DateTime d) {
    final l10n = AppLocalizations.of(context)!;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    final hhmm =
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (diff <= 0) return l10n.todayAt(hhmm);
    if (diff == 1) return l10n.yesterdayAt(hhmm);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final entries = _filtered;
    return Scaffold(
      appBar: _selecting
          ? AppBar(
              leading: IconButton(
                icon: const Icon(Icons.close),
                tooltip: l10n.exitSelection,
                onPressed: _exitSelecting,
              ),
              title: Text(l10n.selectedCount(_selected.length)),
              actions: [
                IconButton(
                  icon: Icon(_allSelected ? Icons.deselect : Icons.select_all),
                  tooltip: _allSelected ? l10n.deselectAll : l10n.selectAll,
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
                      decoration: InputDecoration(
                          hintText: l10n.searchHint,
                          border: InputBorder.none),
                      onChanged: (_) => setState(() {}),
                    )
                  : Text(l10n.historyTitle),
              actions: [
                IconButton(
                  icon:
                      Icon(_searching ? Icons.close : Icons.search_outlined),
                  tooltip: l10n.search,
                  onPressed: _toggleSearch,
                ),
                IconButton(
                  icon: const Icon(Icons.checklist),
                  tooltip: l10n.select,
                  onPressed: _toggleSelecting,
                ),
                IconButton(
                  icon: const Icon(Icons.settings_outlined),
                  tooltip: l10n.settings,
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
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
              return RoundedProgress(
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
                      label: Text(l10n.share),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _selected.isEmpty ? null : _batchExport,
                      icon: const Icon(Icons.ios_share_outlined),
                      label: Text(l10n.export),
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
                      label: Text(l10n.delete),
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
            MaterialPageRoute<void>(
                builder: (_) => ConversationSetupPage(asr: widget.asr)),
          );
          _reload(); // a new conversation may have been recorded
        },
        icon: const Icon(Icons.mic_rounded),
        label: Text(l10n.newConversation),
      ),
    );
  }

  Widget _buildList(List<ConversationEntry> entries) {
    final scheme = Theme.of(context).colorScheme;
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_entries.isEmpty) {
      final l10n = AppLocalizations.of(context)!;
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.graphic_eq_rounded, size: 56, color: scheme.primary),
            const SizedBox(height: 12),
            Text(l10n.emptyHistory,
                style: TextStyle(color: scheme.onSurface)),
            const SizedBox(height: 4),
            Text(l10n.emptyHistoryHint,
                style:
                    TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
          ],
        ),
      );
    }
    if (entries.isEmpty) {
      return Center(
        child: Text(
            AppLocalizations.of(context)!
                .searchNoMatch(_searchCtrl.text.trim()),
            style: TextStyle(color: scheme.onSurfaceVariant)),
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
    final task = _tasks.taskFor(e.path);
    final busy = task?.busy ?? false;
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
                tooltip: AppLocalizations.of(context)!.more,
                onSelected: (v) {
                  if (v == 'rename') _rename(e);
                  if (v == 'export') {
                    showExportSheet(context, items: [
                      (title: e.title, txtPath: e.path, modified: e.modified),
                    ]);
                  }
                  if (v == 'delete') _delete(e);
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'rename',
                    enabled: !busy,
                    child: ListTile(
                      leading: const Icon(Icons.edit_outlined),
                      title: Text(AppLocalizations.of(context)!.rename),
                      contentPadding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  PopupMenuItem(
                    value: 'export',
                    enabled: !busy,
                    child: ListTile(
                      leading: const Icon(Icons.ios_share_outlined),
                      title: Text(AppLocalizations.of(context)!.export),
                      contentPadding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    enabled: !busy,
                    child: ListTile(
                      leading: const Icon(Icons.delete_outline),
                      title: Text(AppLocalizations.of(context)!.delete),
                      contentPadding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
          ],
        ),
        if (task != null && task.status != ConversationStatus.idle) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              if (busy) ...[
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  conversationStatusLabel(
                    task.status,
                    AppLocalizations.of(context)!,
                  ),
                ),
              ),
            ],
          ),
        ],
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
          AppLocalizations.of(context)!.entryMeta(chars, _relativeDate(e.modified)),
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Dismissible(
        key: ValueKey(e.path),
        // Swipe-to-delete conflicts with selection taps — disabled in batch mode.
        direction: _selecting || busy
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
          _tasks.forget(e.path);
          setState(() => _entries.removeWhere((x) => x.path == e.path));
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
                    await Navigator.of(context).push(MaterialPageRoute<void>(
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
                        onChanged: busy ? null : (_) => _toggleSelected(e.path),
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
