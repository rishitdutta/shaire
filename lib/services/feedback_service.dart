import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'expense_write_service.dart';
import 'logger_service.dart';
import 'offline_queue_service.dart';

class FeedbackSubmitResult {
  final bool queuedOffline;
  final String clientId;
  final int? feedbackId;

  const FeedbackSubmitResult({
    required this.queuedOffline,
    required this.clientId,
    this.feedbackId,
  });
}

/// Submits user bug reports / feature requests + optional diagnostic logs.
///
/// Offline-first: assigns a deterministic `client_id` up front, sends via the
/// idempotent `submit_app_feedback` RPC (falling back to table insert on older
/// schemas), and queues through [OfflineQueueService] if the network is down.
class FeedbackService {
  FeedbackService._();

  static const Set<String> validCategories = {'bug', 'feature', 'other'};
  static const int maxMessageLength = 4000;
  static const int maxLogsLength = 24000;

  static String normalizeCategory(String category) {
    final normalized = category.trim().toLowerCase();
    return validCategories.contains(normalized) ? normalized : 'other';
  }

  /// Truncates diagnostic logs cleanly from the tail so the most recent log
  /// entries are preserved within [maxLogsLength].
  static String? sanitizeLogs(String? rawLogs) {
    if (rawLogs == null) return null;
    final trimmed = rawLogs.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.length <= maxLogsLength) return trimmed;
    final start = trimmed.length - maxLogsLength;
    return '[...truncated earlier logs...]\n${trimmed.substring(start)}';
  }

  /// Builds a normalized feedback payload suitable for either immediate RPC
  /// submission or enqueueing in [OfflineQueueService].
  static Map<String, dynamic> buildPayload({
    required String category,
    required String message,
    bool includeLogs = true,
    String? logsOverride,
    String? appVersion,
    String? platform,
    String? clientId,
  }) {
    final trimmedMessage = message.trim();
    if (trimmedMessage.isEmpty) {
      throw ArgumentError('Feedback message cannot be empty.');
    }
    final boundedMessage = trimmedMessage.length > maxMessageLength
        ? trimmedMessage.substring(0, maxMessageLength)
        : trimmedMessage;

    final String? rawLogs =
        includeLogs ? (logsOverride ?? LoggerService.exportAsText()) : null;

    return {
      'category': normalizeCategory(category),
      'message': boundedMessage,
      'app_version': appVersion,
      'platform': platform ?? defaultTargetPlatform.name,
      'logs': sanitizeLogs(rawLogs),
      'client_id':
          (clientId != null && clientId.isNotEmpty) ? clientId : const Uuid().v4(),
    };
  }

  static Future<String?> _resolveAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final v = info.version.trim();
      final b = info.buildNumber.trim();
      if (v.isEmpty) return null;
      return b.isEmpty ? v : '$v+$b';
    } catch (_) {
      return null;
    }
  }

  /// Submits feedback immediately or queues it offline if the network fails.
  static Future<FeedbackSubmitResult> submit({
    required String category,
    required String message,
    bool includeLogs = true,
    String? logsOverride,
    String? clientId,
    SupabaseClient? client,
  }) async {
    final appVersion = await _resolveAppVersion();
    final payload = buildPayload(
      category: category,
      message: message,
      includeLogs: includeLogs,
      logsOverride: logsOverride,
      appVersion: appVersion,
      clientId: clientId,
    );
    final cid = payload['client_id'] as String;

    try {
      final id = await sendOnline(payload: payload, client: client);
      return FeedbackSubmitResult(
        queuedOffline: false,
        clientId: cid,
        feedbackId: id,
      );
    } catch (e) {
      if (ExpenseWriteService.isNetworkError(e)) {
        await OfflineQueueService.instance.enqueue('submit_feedback', payload);
        return FeedbackSubmitResult(
          queuedOffline: true,
          clientId: cid,
        );
      }
      rethrow;
    }
  }

  /// Sends a pre-built feedback [payload] online (also used by
  /// [OfflineQueueService] replay). Returns the server feedback id when known.
  static Future<int?> sendOnline({
    required Map<String, dynamic> payload,
    SupabaseClient? client,
  }) async {
    final supabase = client ?? Supabase.instance.client;
    final category =
        normalizeCategory(payload['category']?.toString() ?? 'other');
    final message = (payload['message']?.toString() ?? '').trim();
    if (message.isEmpty) {
      throw ArgumentError('Feedback message cannot be empty.');
    }
    final clientId = payload['client_id']?.toString();
    final appVersion = payload['app_version']?.toString();
    final platform = payload['platform']?.toString();
    final logs = payload['logs']?.toString();

    try {
      final res = await supabase.rpc('submit_app_feedback', params: {
        'p_category': category,
        'p_message': message,
        'p_app_version': appVersion,
        'p_platform': platform,
        'p_logs': logs,
        'p_client_id': clientId,
      });
      return (res as num?)?.toInt();
    } on PostgrestException catch (e) {
      if (!ExpenseWriteService.isMissingRpc(e, 'submit_app_feedback')) {
        rethrow;
      }
      final uid = supabase.auth.currentUser?.id;
      if (uid == null) rethrow;
      try {
        final inserted = await supabase
            .from('app_feedback')
            .insert({
              'user_id': uid,
              'category': category,
              'message': message,
              'app_version': appVersion,
              'platform': platform,
              'logs': logs,
              if (clientId != null && clientId.isNotEmpty) 'client_id': clientId,
            })
            .select('id')
            .maybeSingle();
        return (inserted?['id'] as num?)?.toInt();
      } on PostgrestException catch (dup) {
        // Unique client_id retry succeeded earlier on the server.
        if (dup.code == '23505') return null;
        rethrow;
      }
    }
  }
}
