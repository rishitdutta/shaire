import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/feedback_service.dart';
import '../services/friendly_error.dart';
import '../services/logger_service.dart';

/// Modal bottom sheet allowing the user to submit bug reports, feature ideas,
/// or general feedback along with optional recent in-app diagnostic logs.
class FeedbackSheet extends StatefulWidget {
  const FeedbackSheet({super.key});

  /// Opens the feedback bottom sheet and surfaces confirmation upon submit.
  static Future<FeedbackSubmitResult?> show(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final result = await showModalBottomSheet<FeedbackSubmitResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const FeedbackSheet(),
    );

    if (result != null && messenger != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            result.queuedOffline
                ? 'Feedback saved offline — will send automatically when back online.'
                : 'Thanks! Your feedback has been sent.',
          ),
        ),
      );
    }
    return result;
  }

  @override
  State<FeedbackSheet> createState() => _FeedbackSheetState();
}

class _FeedbackSheetState extends State<FeedbackSheet> {
  final TextEditingController _messageController = TextEditingController();
  String _category = 'bug';
  bool _includeLogs = true;
  bool _submitting = false;
  String? _error;

  static const List<({String id, String label, IconData icon})> _categories = [
    (id: 'bug', label: 'Bug Report', icon: Icons.bug_report_outlined),
    (id: 'feature', label: 'Feature Idea', icon: Icons.lightbulb_outline),
    (id: 'other', label: 'Other', icon: Icons.chat_bubble_outline),
  ];

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final msg = _messageController.text.trim();
    if (msg.isEmpty) {
      setState(() => _error = 'Please describe your issue or idea first.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final result = await FeedbackService.submit(
        category: _category,
        message: msg,
        includeLogs: _includeLogs,
      );
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      Navigator.pop(context, result);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = friendlyError(e, fallback: 'Could not send feedback.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final logCount = LoggerService.entries.length;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          4,
          20,
          MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Send Feedback',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Spot a glitch or have a feature request? Let us know.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in _categories)
                    ChoiceChip(
                      avatar: Icon(c.icon, size: 17),
                      label: Text(c.label),
                      selected: _category == c.id,
                      onSelected: _submitting
                          ? null
                          : (_) => setState(() => _category = c.id),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _messageController,
                enabled: !_submitting,
                minLines: 4,
                maxLines: 7,
                maxLength: FeedbackService.maxMessageLength,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Details',
                  hintText: _category == 'bug'
                      ? 'What happened, and what did you expect?'
                      : 'Tell us what would make Shaire better...',
                  alignLabelWithHint: true,
                  errorText: _error,
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
              const SizedBox(height: 4),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: _includeLogs,
                onChanged: _submitting
                    ? null
                    : (val) => setState(() => _includeLogs = val),
                title: const Text('Include recent app logs'),
                subtitle: Text(
                  logCount > 0
                      ? 'Attaches the last $logCount diagnostic log entries'
                      : 'No local diagnostic entries recorded yet',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                onPressed: _submitting ? null : _submit,
                icon: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send_rounded, size: 18),
                label: Text(_submitting ? 'Sending...' : 'Send Feedback'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
