import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/logger_service.dart';

class Notification {
  final int id;
  final String userId;
  final String type;
  final String content;
  final int? relatedEntityId;
  final String? relatedEntityType;
  final bool isRead;
  final DateTime createdAt;

  Notification({
    required this.id,
    required this.userId,
    required this.type,
    required this.content,
    this.relatedEntityId,
    this.relatedEntityType,
    required this.isRead,
    required this.createdAt,
  });

  factory Notification.fromJson(Map<String, dynamic> json) {
    return Notification(
      id: (json['id'] as num).toInt(),
      userId: json['user_id'] as String,
      type: json['type'] as String,
      content: json['content'] as String,
      relatedEntityId: (json['related_entity_id'] as num?)?.toInt(),
      relatedEntityType: json['related_entity_type'] as String?,
      isRead: json['is_read'] as bool? ?? false,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'type': type,
      'content': content,
      'related_entity_id': relatedEntityId,
      'related_entity_type': relatedEntityType,
      'is_read': isRead,
      'created_at': createdAt.toIso8601String(),
    };
  }
}

class ReminderResult {
  final bool sent;
  final Duration? cooldownRemaining;
  final String? errorMessage;

  const ReminderResult({
    required this.sent,
    this.cooldownRemaining,
    this.errorMessage,
  });
}

class NotificationService {
  final SupabaseClient supabase = Supabase.instance.client;

  static const String _reminderPrefix = 'settle_reminder_sent_at_';
  static const Duration reminderCooldown = Duration(hours: 24);

  static String currentUserDisplayName(SupabaseClient client) {
    final user = client.auth.currentUser;
    final metaName = user?.userMetadata?['full_name'] as String? ??
        user?.userMetadata?['name'] as String? ??
        user?.userMetadata?['username'] as String?;
    if (metaName != null && metaName.trim().isNotEmpty) {
      return metaName.trim();
    }
    if (user?.email != null && user!.email!.isNotEmpty) {
      return user.email!.split('@').first;
    }
    return 'Someone';
  }

  Future<Notification?> fetchNotification(int id) async {
    try {
      final response = await supabase
          .from('notifications')
          .select('*')
          .eq('id', id)
          .maybeSingle();
      if (response == null) return null;
      return Notification.fromJson(response);
    } catch (error) {
      LoggerService.error('Error fetching notification: $error');
      return null;
    }
  }

  Future<bool> createNotification(Notification notification) async {
    try {
      final json = notification.toJson();
      if (notification.id == 0) {
        json.remove('id');
      }
      await supabase.from('notifications').insert(json);
      return true;
    } catch (error) {
      LoggerService.error('Error creating notification: $error');
      return false;
    }
  }

  /// Sends notifications to multiple registered users in a single batch,
  /// automatically skipping the current user and any empty IDs.
  Future<void> notifyUsersBatch({
    required Iterable<String> recipientUserIds,
    required String type,
    required String Function(String recipientId) contentBuilder,
    int? relatedEntityId,
    String? relatedEntityType,
  }) async {
    final me = supabase.auth.currentUser?.id;
    final targets = recipientUserIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty && id != me)
        .toSet()
        .toList();
    if (targets.isEmpty) return;

    final now = DateTime.now().toIso8601String();
    final rows = targets
        .map((uid) => {
              'user_id': uid,
              'type': type,
              'content': contentBuilder(uid),
              'related_entity_id': relatedEntityId,
              'related_entity_type': relatedEntityType,
              'is_read': false,
              'created_at': now,
            })
        .toList();

    try {
      await supabase.from('notifications').insert(rows);
    } catch (error) {
      LoggerService.warning('Batch notification insert failed: $error');
    }
  }

  /// Sends a settle-up reminder to [toUserId] at most once every 24 hours.
  Future<ReminderResult> sendSettlementReminder({
    required String toUserId,
    required double amountOwed,
    required String formattedAmount,
  }) async {
    final me = supabase.auth.currentUser?.id;
    if (me == null) {
      return const ReminderResult(
        sent: false,
        errorMessage: 'Not signed in',
      );
    }
    if (toUserId == me || amountOwed <= 0) {
      return const ReminderResult(
        sent: false,
        errorMessage: 'Nothing to remind for',
      );
    }

    final prefs = await SharedPreferences.getInstance();
    final key = '$_reminderPrefix${me}_$toUserId';
    final lastIso = prefs.getString(key);
    if (lastIso != null) {
      final lastSent = DateTime.tryParse(lastIso);
      if (lastSent != null) {
        final elapsed = DateTime.now().difference(lastSent);
        if (elapsed < reminderCooldown) {
          return ReminderResult(
            sent: false,
            cooldownRemaining: reminderCooldown - elapsed,
          );
        }
      }
    }

    try {
      final senderName = currentUserDisplayName(supabase);
      await supabase.from('notifications').insert({
        'user_id': toUserId,
        'type': 'settle_reminder',
        'content':
            '$senderName sent a friendly reminder to settle $formattedAmount',
        'related_entity_type': 'reminder',
        'is_read': false,
        'created_at': DateTime.now().toIso8601String(),
      });
      await prefs.setString(key, DateTime.now().toIso8601String());
      return const ReminderResult(sent: true);
    } catch (e) {
      LoggerService.warning('Failed to send settlement reminder: $e');
      return ReminderResult(sent: false, errorMessage: e.toString());
    }
  }

  Future<bool> updateNotification(Notification notification) async {
    try {
      await supabase
          .from('notifications')
          .update(notification.toJson())
          .eq('id', notification.id);
      return true;
    } catch (error) {
      LoggerService.error('Error updating notification: $error');
      return false;
    }
  }

  Future<bool> deleteNotification(int id) async {
    try {
      await supabase.from('notifications').delete().eq('id', id);
      return true;
    } catch (error) {
      LoggerService.error('Error deleting notification: $error');
      return false;
    }
  }

  Future<void> markRead(int id) async {
    try {
      await supabase
          .from('notifications')
          .update({'is_read': true}).eq('id', id);
    } catch (_) {}
  }

  Future<void> clearAllForUser(String userId) async {
    await supabase.from('notifications').delete().eq('user_id', userId);
  }

  Future<List<Notification>> fetchRecentForUser(String userId,
      {int limit = 50}) async {
    final rows = await supabase
        .from('notifications')
        .select('*')
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .limit(limit);
    return rows.map((json) => Notification.fromJson(json)).toList();
  }

  Future<int> unreadCountForUser(String userId) async {
    try {
      final count = await supabase
          .from('notifications')
          .count(CountOption.exact)
          .eq('user_id', userId)
          .eq('is_read', false);
      return count;
    } catch (error) {
      LoggerService.warning('Error counting unread notifications: $error');
      return 0;
    }
  }

  Future<void> markAllReadForUser(String userId) async {
    await supabase
        .from('notifications')
        .update({'is_read': true})
        .eq('user_id', userId)
        .eq('is_read', false);
  }
}
