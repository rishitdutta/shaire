class GroupEventMember {
  final String userId;
  final bool isCustom;
  final String? username;
  final String? fullName;
  final String? avatarUrl;

  const GroupEventMember({
    required this.userId,
    this.isCustom = false,
    this.username,
    this.fullName,
    this.avatarUrl,
  });

  String get displayName {
    final full = fullName?.trim();
    if (full != null && full.isNotEmpty) return full;
    final user = username?.trim();
    if (user != null && user.isNotEmpty && user != 'custom_friend') return user;
    return 'Member';
  }

  factory GroupEventMember.fromJson(Map<String, dynamic> json) {
    final uid = (json['user_id'] ?? json['custom_friend_id'] ?? '').toString();
    return GroupEventMember(
      userId: uid,
      isCustom: json['is_custom'] == true,
      username: json['username']?.toString(),
      fullName: json['full_name']?.toString(),
      avatarUrl: json['avatar_url']?.toString(),
    );
  }

  Map<String, dynamic> toRpcJson() => isCustom
      ? {'custom_friend_id': userId}
      : {'user_id': userId};
}

class GroupEvent {
  static const String statusActive = 'active';
  static const String statusEnded = 'ended';
  static const String statusArchived = 'archived';

  final int id;
  final int groupId;
  final String name;
  final String? emoji;
  final String? description;
  final DateTime? startDate;
  final DateTime? endDate;
  final String? currency;
  final String status;
  final String createdBy;
  final String? clientId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<GroupEventMember> members;
  final int expenseCount;
  final Map<String, double> totalsByCurrency;

  const GroupEvent({
    required this.id,
    required this.groupId,
    required this.name,
    this.emoji,
    this.description,
    this.startDate,
    this.endDate,
    this.currency,
    this.status = statusActive,
    required this.createdBy,
    this.clientId,
    required this.createdAt,
    required this.updatedAt,
    this.members = const [],
    this.expenseCount = 0,
    this.totalsByCurrency = const {},
  });

  String get displayLabel {
    final e = emoji?.trim();
    if (e != null && e.isNotEmpty) return '$e $name';
    return name;
  }

  List<String> get memberIds => members.map((m) => m.userId).toList();

  bool hasMember(String id) => members.any((m) => m.userId == id);

  bool get isActive => status == statusActive;
  bool get isEnded => status == statusEnded;
  bool get isArchived => status == statusArchived;

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  /// True when [status] is `'active'` and [reference] falls within
  /// `[startDate, endDate]` (inclusive, date-only).
  bool isLiveAt(DateTime reference) {
    if (status != statusActive) return false;
    if (startDate == null && endDate == null) return false;
    final day = _dateOnly(reference);
    if (startDate != null && day.isBefore(_dateOnly(startDate!))) {
      return false;
    }
    if (endDate != null && day.isAfter(_dateOnly(endDate!))) {
      return false;
    }
    return true;
  }

  bool get isLive => isLiveAt(DateTime.now());

  /// True when [status] is `'active'` and [startDate] is strictly in the future
  /// relative to [reference] (date-only).
  bool isUpcomingAt(DateTime reference) {
    if (status != statusActive || startDate == null) return false;
    return _dateOnly(startDate!).isAfter(_dateOnly(reference));
  }

  bool get isUpcoming => isUpcomingAt(DateTime.now());

  bool isPastEndDateAt(DateTime reference) {
    if (endDate == null) return false;
    return _dateOnly(reference).isAfter(_dateOnly(endDate!));
  }

  /// Whether the trip/event is explicitly ended or past its end date.
  bool get isOver =>
      status == statusEnded ||
      (status == statusActive && isPastEndDateAt(DateTime.now()));

  /// Headline total for the preferred currency (or largest currency if absent).
  MapEntry<String, double>? primaryTotal(String preferredCurrency) {
    if (totalsByCurrency.isEmpty) return null;
    if (totalsByCurrency.containsKey(preferredCurrency)) {
      return MapEntry(
        preferredCurrency,
        totalsByCurrency[preferredCurrency] ?? 0.0,
      );
    }
    final sorted = totalsByCurrency.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted.first;
  }

  GroupEvent copyWith({
    int? id,
    int? groupId,
    String? name,
    String? emoji,
    String? description,
    DateTime? startDate,
    DateTime? endDate,
    String? currency,
    String? status,
    String? createdBy,
    String? clientId,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<GroupEventMember>? members,
    int? expenseCount,
    Map<String, double>? totalsByCurrency,
  }) {
    return GroupEvent(
      id: id ?? this.id,
      groupId: groupId ?? this.groupId,
      name: name ?? this.name,
      emoji: emoji ?? this.emoji,
      description: description ?? this.description,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      currency: currency ?? this.currency,
      status: status ?? this.status,
      createdBy: createdBy ?? this.createdBy,
      clientId: clientId ?? this.clientId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      members: members ?? this.members,
      expenseCount: expenseCount ?? this.expenseCount,
      totalsByCurrency: totalsByCurrency ?? this.totalsByCurrency,
    );
  }

  static DateTime? _parseDate(dynamic raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    if (s.isEmpty) return null;
    return DateTime.tryParse(s);
  }

  factory GroupEvent.fromJson(Map<String, dynamic> json) {
    final rawMembers = json['members'] as List? ?? const [];
    final rawTotals = json['totals_by_currency'];
    final totals = <String, double>{};
    if (rawTotals is Map) {
      rawTotals.forEach((k, v) {
        final parsed = v is num ? v.toDouble() : double.tryParse('$v') ?? 0.0;
        if (parsed > 0) totals[k.toString()] = parsed;
      });
    }

    return GroupEvent(
      id: (json['id'] as num?)?.toInt() ?? 0,
      groupId: (json['group_id'] as num?)?.toInt() ?? 0,
      name: (json['name'] ?? '').toString(),
      emoji: json['emoji']?.toString(),
      description: json['description']?.toString(),
      startDate: _parseDate(json['start_date']),
      endDate: _parseDate(json['end_date']),
      currency: json['currency']?.toString(),
      status: (json['status'] ?? statusActive).toString(),
      createdBy: (json['created_by'] ?? '').toString(),
      clientId: json['client_id']?.toString(),
      createdAt: _parseDate(json['created_at']) ?? DateTime.now(),
      updatedAt: _parseDate(json['updated_at']) ?? DateTime.now(),
      members: rawMembers
          .whereType<Map>()
          .map((m) => GroupEventMember.fromJson(Map<String, dynamic>.from(m)))
          .toList(),
      expenseCount: (json['expense_count'] as num?)?.toInt() ?? 0,
      totalsByCurrency: totals,
    );
  }

  Map<String, dynamic> toRpcJson() => {
        'group_id': groupId,
        'name': name.trim(),
        if (emoji != null && emoji!.trim().isNotEmpty) 'emoji': emoji!.trim(),
        if (description != null && description!.trim().isNotEmpty)
          'description': description!.trim(),
        'start_date': startDate != null
            ? '${startDate!.year.toString().padLeft(4, '0')}-'
                '${startDate!.month.toString().padLeft(2, '0')}-'
                '${startDate!.day.toString().padLeft(2, '0')}'
            : null,
        'end_date': endDate != null
            ? '${endDate!.year.toString().padLeft(4, '0')}-'
                '${endDate!.month.toString().padLeft(2, '0')}-'
                '${endDate!.day.toString().padLeft(2, '0')}'
            : null,
        if (currency != null && currency!.trim().isNotEmpty)
          'currency': currency!.trim(),
        'status': status,
      };
}
