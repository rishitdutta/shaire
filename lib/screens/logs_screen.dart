import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../services/activity_log_service.dart';
import '../services/logger_service.dart';

class LogsScreen extends StatefulWidget {
  const LogsScreen({super.key});

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  List<Map<String, dynamic>> _activityLogs = [];
  bool _loadingActivity = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadActivityLogs();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadActivityLogs() async {
    setState(() => _loadingActivity = true);
    final logs = await ActivityLogService.fetchAllLogs();
    if (!mounted) return;
    setState(() {
      _activityLogs = logs;
      _loadingActivity = false;
    });
  }

  IconData _actionIcon(String? action) {
    switch (action) {
      case 'create':
        return Icons.add_circle_outline;
      case 'edit':
        return Icons.edit_outlined;
      case 'delete':
        return Icons.delete_outline;
      case 'settle':
        return Icons.handshake_outlined;
      default:
        return Icons.history;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final fmt = DateFormat('MMM d, h:mm a');

    return Scaffold(
      appBar: AppBar(
        title: const Text('Activity & Logs'),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy_all_outlined),
            tooltip: 'Copy App Logs',
            onPressed: () async {
              final text = LoggerService.exportAsText();
              if (text.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('No app logs to copy')),
                );
                return;
              }
              await Clipboard.setData(ClipboardData(text: text));
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('App logs copied to clipboard')),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_sweep_outlined),
            tooltip: 'Clear App Logs',
            onPressed: () {
              LoggerService.clearLogs();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('App logs cleared')),
              );
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'EDIT & ACTIVITY'),
            Tab(text: 'APP LOGS'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          RefreshIndicator(
            onRefresh: _loadActivityLogs,
            child: _loadingActivity
                ? const Center(child: CircularProgressIndicator())
                : _activityLogs.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: const [
                          SizedBox(height: 80),
                          Center(child: Text('No edit or activity logs yet.')),
                        ],
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(12),
                        itemCount: _activityLogs.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (_, idx) {
                          final log = _activityLogs[idx];
                          final dt = DateTime.tryParse(
                              log['created_at']?.toString() ?? '');
                          return Card(
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: colorScheme.primaryContainer,
                                child: Icon(
                                  _actionIcon(log['action']?.toString()),
                                  color: colorScheme.onPrimaryContainer,
                                ),
                              ),
                              title: Text(
                                log['summary']?.toString() ?? 'Activity',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600),
                              ),
                              subtitle: Text(
                                '${log['action']?.toString().toUpperCase() ?? ''} • ${dt != null ? fmt.format(dt.toLocal()) : ''}',
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          );
                        },
                      ),
          ),
          ValueListenableBuilder<List<AppLogEntry>>(
            valueListenable: LoggerService.entriesNotifier,
            builder: (context, entries, _) {
              if (entries.isEmpty) {
                return const Center(child: Text('No app logs recorded yet.'));
              }
              return ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: entries.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, idx) {
                  final e = entries[idx];
                  final isErr = e.level == 'ERROR';
                  final isWarn = e.level == 'WARN';
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: isErr
                                    ? colorScheme.errorContainer
                                    : isWarn
                                        ? Colors.amber.withValues(alpha: 0.2)
                                        : colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                e.level,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: isErr
                                      ? colorScheme.onErrorContainer
                                      : colorScheme.onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              DateFormat('HH:mm:ss').format(e.timestamp),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          e.message,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontFamily: 'monospace',
                          ),
                        ),
                        if (e.error != null)
                          Text(
                            e.error!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontFamily: 'monospace',
                              color: colorScheme.error,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }
}
