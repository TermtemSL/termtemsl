import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../services/auth_scope.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, this.api});
  final ApiService? api;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  ApiService? _api;
  List<Map<String, dynamic>>? _entries;
  String? _error;
  bool _busy = false;
  int _offset = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_api != null) return;
    _api =
        widget.api ??
        ApiService(tokenProvider: AuthScope.of(context).accessToken);
    _load();
  }

  @override
  void dispose() {
    if (widget.api == null) _api?.close();
    super.dispose();
  }

  Future<void> _load({int? offset}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final next = offset ?? _offset;
      final entries = await _api!.history(offset: next);
      if (mounted) {
        setState(() {
          _entries = entries;
          _offset = next;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is ApiException
              ? e.message
              : 'Cannot load your history.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(String id) async {
    // Keep the dialog inside the signed-in navigator so logout dismisses it.
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (context) => AlertDialog(
        title: const Text('Delete this translation?'),
        content: const Text('The saved result will be permanently removed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _busy = true);
    try {
      await _api!.deleteHistory(id);
    } catch (e) {
      if (!mounted) return;
      if (e is! ApiException || e.statusCode != 404) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not delete this result. Please retry.'),
          ),
        );
        setState(() => _busy = false);
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      if (_entries?.length == 1 && _offset > 0) _offset -= 50;
      _entries = null;
      _busy = false;
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    return Scaffold(
      bottomNavigationBar:
          entries != null && (_offset > 0 || entries.length == 50)
          ? SafeArea(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Newer results',
                    icon: const Icon(Icons.chevron_left),
                    onPressed: _busy || _offset == 0
                        ? null
                        : () => _load(offset: _offset - 50),
                  ),
                  Text('Page ${_offset ~/ 50 + 1}'),
                  IconButton(
                    tooltip: 'Older results',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _busy || entries.length < 50 || _offset >= 100000
                        ? null
                        : () => _load(offset: _offset + 50),
                  ),
                ],
              ),
            )
          : null,
      appBar: AppBar(
        title: const Text('Translation history'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Padding(padding: const EdgeInsets.all(20), child: Text(_error!))
            else if (entries != null && entries.isEmpty)
              Expanded(
                child: Center(
                  child: Text(
                    _offset == 0
                        ? 'No saved translations yet.'
                        : 'No older results.',
                  ),
                ),
              )
            else if (entries != null) ...[
              Expanded(
                child: ListView.separated(
                  key: ValueKey(_offset),
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final item = entries[index];
                    final score = item['confidence'];
                    final date = DateTime.tryParse('${item['created_at']}')
                        ?.toLocal();
                    final percent = score is num
                        ? '${(score * 100).round()}%'
                        : '–';
                    return ListTile(
                      leading: Icon(
                        item['source'] == 'camera'
                            ? Icons.videocam_outlined
                            : Icons.upload_file,
                      ),
                      title: Text('${item['label']}'),
                      subtitle: Text(
                        '$percent · ${date?.toString().split(".").first ?? ""}',
                      ),
                      trailing: IconButton(
                        tooltip: 'Delete translation',
                        onPressed: _busy
                            ? null
                            : () => _delete('${item['id']}'),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
