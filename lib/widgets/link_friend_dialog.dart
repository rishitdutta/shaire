import 'package:flutter/material.dart';
import '../providers/friend_provider.dart';
import '../services/friendly_error.dart';

class LinkFriendDialog extends StatefulWidget {
  final FriendProvider friendProvider;
  final String customFriendId;
  final String friendName;

  const LinkFriendDialog({
    super.key,
    required this.friendProvider,
    required this.customFriendId,
    required this.friendName,
  });

  /// Shows the dialog. Returns null if cancelled; otherwise the account, and
  /// whether it is linked already or waiting for them to accept.
  static Future<({bool merged, String userId})?> show(
    BuildContext context, {
    required FriendProvider friendProvider,
    required String customFriendId,
    required String friendName,
  }) {
    return showDialog<({bool merged, String userId})>(
      context: context,
      builder: (ctx) => LinkFriendDialog(
        friendProvider: friendProvider,
        customFriendId: customFriendId,
        friendName: friendName,
      ),
    );
  }

  @override
  State<LinkFriendDialog> createState() => _LinkFriendDialogState();
}

class _LinkFriendDialogState extends State<LinkFriendDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit() async {
    final input = _controller.text.trim();
    if (input.isEmpty) {
      setState(() {
        _errorMessage = 'Please enter a username or email';
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final result = await widget.friendProvider
          .linkCustomFriend(widget.customFriendId, input);
      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        Navigator.pop(context, result);
        messenger.showSnackBar(
          SnackBar(
            content: Text(result.merged
                ? '${widget.friendName} connected to $input!'
                : 'Friend request sent. ${widget.friendName} will be connected once they accept.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Connect ${widget.friendName}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Link ${widget.friendName} to their Shaire account to sync shared expenses and balances.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            autofocus: true,
            enabled: !_isSubmitting,
            onSubmitted: (_) => _handleSubmit(),
            onChanged: (_) {
              if (_errorMessage != null) {
                setState(() => _errorMessage = null);
              }
            },
            decoration: InputDecoration(
              labelText: 'Username or Email',
              hintText: 'e.g. alex or alex@gmail.com',
              errorText: _errorMessage,
              prefixIcon: const Icon(Icons.person_search),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          onPressed: _isSubmitting ? null : _handleSubmit,
          child: _isSubmitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('CONNECT'),
        ),
      ],
    );
  }
}
