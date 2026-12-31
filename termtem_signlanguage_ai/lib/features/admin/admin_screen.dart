import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../services/auth_scope.dart';

/// The profile link is a convenience. Go checks the allowlist on every page.
class AdminLink extends StatefulWidget {
  const AdminLink({super.key});

  @override
  State<AdminLink> createState() => _AdminLinkState();
}

class _AdminLinkState extends State<AdminLink> {
  ApiService? _api;
  Future<bool>? _allowed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _api ??= ApiService(tokenProvider: AuthScope.of(context).accessToken);
    _allowed ??= _api!.isAdmin();
  }

  @override
  void dispose() {
    _api?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _allowed,
    builder: (context, snapshot) => snapshot.data == true
        ? TextButton.icon(
            icon: const Icon(Icons.admin_panel_settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => AdminScreen(api: _api!)),
            ),
            label: const Text('Admin users'),
          )
        : const SizedBox.shrink(),
  );
}

class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key, required this.api});
  final ApiService api;

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  int _offset = 0;
  late Future<List<Map<String, dynamic>>> _page = widget.api.users(_offset);

  void _load(int offset) {
    setState(() {
      _offset = offset;
      _page = widget.api.users(offset);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Admin users')),
    body: SafeArea(
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: _page,
        builder: (context, snapshot) {
          // Never leave stale rows visible if an admin loses permission.
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Text(
                snapshot.error is ApiException
                    ? (snapshot.error as ApiException).message
                    : 'Could not load users.',
              ),
            );
          }
          final rows = snapshot.requireData;
          return Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Accounts · Read only'),
              ),
              Expanded(
                child: rows.isEmpty
                    ? const Center(child: Text('No more users.'))
                    : ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, index) {
                          final row = rows[index];
                          final date = DateTime.tryParse('${row['created_at']}')
                              ?.toLocal();
                          return ListTile(
                            leading: const Icon(Icons.person_outline),
                            title: SelectableText('${row['id']}'),
                            subtitle: Text(
                              'Joined ${date?.toString().split(" ").first ?? "–"}',
                            ),
                          );
                        },
                      ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Previous',
                    icon: const Icon(Icons.chevron_left),
                    onPressed: _offset == 0 ? null : () => _load(_offset - 50),
                  ),
                  Text('Page ${_offset ~/ 50 + 1}'),
                  IconButton(
                    tooltip: 'Next',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: rows.length == 50 && _offset < 100000
                        ? () => _load(_offset + 50)
                        : null,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    ),
  );
}
