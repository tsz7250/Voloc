import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import 'transcript_store.dart';

/// Conversation history: newest first, swipe left to delete, tap to view.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final TranscriptStore _store = TranscriptStore();
  late Future<List<ConversationEntry>> _entries;

  @override
  void initState() {
    super.initState();
    _entries = _store.list();
  }

  void _reload() {
    setState(() {
      _entries = _store.list();
    });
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('歷史對話')),
      body: FutureBuilder<List<ConversationEntry>>(
        future: _entries,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final entries = snap.data ?? const [];
          if (entries.isEmpty) {
            return const Center(
              child: Text('還沒有對話紀錄', style: TextStyle(color: Colors.grey)),
            );
          }
          return ListView.builder(
            itemCount: entries.length,
            itemBuilder: (context, i) {
              final e = entries[i];
              return Dismissible(
                key: ValueKey(e.path),
                direction: DismissDirection.endToStart,
                background: Container(
                  color: Theme.of(context).colorScheme.errorContainer,
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 24),
                  child: Icon(
                    Icons.delete_outline,
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
                confirmDismiss: (_) => _confirmDelete(e),
                onDismissed: (_) {
                  _store.delete(e.path);
                  _reload();
                },
                child: ListTile(
                  title: Text(e.title),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          TranscriptViewerPage(path: e.path, title: e.title),
                    ));
                    _reload(); // returning from the viewer: refresh timestamps
                  },
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// Read-only full text of one conversation, with a share button.
class TranscriptViewerPage extends StatelessWidget {
  final String path;
  final String title;

  const TranscriptViewerPage(
      {super.key, required this.path, required this.title});

  @override
  Widget build(BuildContext context) {
    final store = TranscriptStore();
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          IconButton(
            icon: const Icon(Icons.share_outlined),
            tooltip: '分享',
            onPressed: () => SharePlus.instance.share(ShareParams(
              files: [XFile(path)],
              text: title,
            )),
          ),
        ],
      ),
      body: FutureBuilder<String>(
        future: store.read(path),
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text('讀取失敗：${snap.error}'));
          }
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SelectableText(
              snap.data ?? '',
              style: const TextStyle(fontSize: 17, height: 1.5),
            ),
          );
        },
      ),
    );
  }
}
