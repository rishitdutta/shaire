import 'dart:async';
import 'package:flutter/material.dart';
import 'package:ota_update/ota_update.dart';
import '../services/app_update_service.dart';

/// Shows a dialog prompting the user to download and install [info] via OTA.
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppUpdateInfo info,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AppUpdateDialog(info: info),
  );
}

class _AppUpdateDialog extends StatefulWidget {
  final AppUpdateInfo info;

  const _AppUpdateDialog({required this.info});

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  StreamSubscription<OtaEvent>? _sub;
  bool _downloading = false;
  double? _progress;
  String? _statusText;
  String? _errorText;

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _startDownload() {
    setState(() {
      _downloading = true;
      _progress = 0;
      _statusText = 'Starting download...';
      _errorText = null;
    });

    _sub?.cancel();
    _sub = AppUpdateService.downloadAndInstall(widget.info).listen(
      (event) {
        if (!mounted) return;
        switch (event.status) {
          case OtaStatus.DOWNLOADING:
            final pct = double.tryParse(event.value ?? '');
            setState(() {
              _progress = pct != null ? (pct / 100.0).clamp(0.0, 1.0) : null;
              _statusText = pct != null
                  ? 'Downloading... ${pct.toStringAsFixed(0)}%'
                  : 'Downloading update...';
            });
            break;
          case OtaStatus.INSTALLING:
            setState(() {
              _progress = 1.0;
              _statusText = 'Opening Android installer...';
            });
            Navigator.of(context).pop();
            break;
          case OtaStatus.ALREADY_RUNNING_ERROR:
            setState(() {
              _downloading = false;
              _errorText = 'An update download is already in progress.';
            });
            break;
          case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
            setState(() {
              _downloading = false;
              _errorText =
                  'Please allow "Install unknown apps" permission for Shaire.';
            });
            break;
          case OtaStatus.INTERNAL_ERROR:
          case OtaStatus.DOWNLOAD_ERROR:
          case OtaStatus.CHECKSUM_ERROR:
          case OtaStatus.INSTALLATION_ERROR:
            setState(() {
              _downloading = false;
              _errorText = 'Update failed (${event.value ?? event.status.name}).';
            });
            break;
          case OtaStatus.CANCELED:
            setState(() {
              _downloading = false;
            });
            break;
          default:
            break;
        }
      },
      onError: (Object err) {
        if (!mounted) return;
        setState(() {
          _downloading = false;
          _errorText = 'Download failed: $err';
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final sizeLabel = widget.info.formattedSize;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.system_update_outlined, color: colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Update Available (${widget.info.tagName})'),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (sizeLabel.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Download size: $sizeLabel',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (widget.info.releaseNotes.isNotEmpty) ...[
              Text(
                "What's new:",
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest
                      .withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  widget.info.releaseNotes,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ] else
              const Text(
                'A newer version of Shaire is ready to download and install.',
              ),
            if (_downloading) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(
                value: _progress,
                minHeight: 6,
                borderRadius: BorderRadius.circular(4),
                backgroundColor: colorScheme.surfaceContainerHighest,
                color: colorScheme.primary,
              ),
              const SizedBox(height: 6),
              Text(
                _statusText ?? 'Downloading...',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (_errorText != null) ...[
              const SizedBox(height: 10),
              Text(
                _errorText!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (!_downloading) ...[
          TextButton(
            onPressed: () async {
              await AppUpdateService.skipVersion(widget.info.tagName);
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('Skip'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Later'),
          ),
          FilledButton.icon(
            onPressed: _startDownload,
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const Text('Update Now'),
          ),
        ] else
          TextButton(
            onPressed: () {
              _sub?.cancel();
              Navigator.of(context).pop();
            },
            child: const Text('Cancel'),
          ),
      ],
    );
  }
}
