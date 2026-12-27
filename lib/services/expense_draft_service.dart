import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/receipt_scanner_section.dart';
import 'logger_service.dart';

class ExpenseDraft {
  final String description;
  final double? totalAmount;
  final String? category;
  final DateTime date;
  final String splitType;
  final List<Map<String, dynamic>> selectedContacts;
  final Map<String, String> individualAmounts;
  final Map<String, String> individualPercents;
  final List<BillEntry> billEntries;
  final String? receiptImagePath;
  final int? currentReceiptId;
  final int? groupId;
  final String? groupName;
  final int? eventId;
  final String? eventName;
  final dynamic friendId;
  final String? friendName;
  final String payerId;
  final String payerName;
  final bool isMultiplePayers;
  final Map<String, double> payerAmounts;
  final bool isPersonal;
  final bool splitExtrasProportionally;
  final DateTime lastUpdated;

  ExpenseDraft({
    this.description = '',
    this.totalAmount,
    this.category,
    DateTime? date,
    this.splitType = 'equal',
    this.selectedContacts = const [],
    this.individualAmounts = const {},
    this.individualPercents = const {},
    this.billEntries = const [],
    this.receiptImagePath,
    this.currentReceiptId,
    this.groupId,
    this.groupName,
    this.eventId,
    this.eventName,
    this.friendId,
    this.friendName,
    this.payerId = 'you',
    this.payerName = 'You',
    this.isMultiplePayers = false,
    this.payerAmounts = const {},
    this.isPersonal = false,
    this.splitExtrasProportionally = true,
    DateTime? lastUpdated,
  })  : date = date ?? DateTime.now(),
        lastUpdated = lastUpdated ?? DateTime.now();

  bool get hasContent =>
      description.trim().isNotEmpty ||
      (totalAmount != null && totalAmount! > 0) ||
      selectedContacts.isNotEmpty ||
      billEntries.isNotEmpty ||
      receiptImagePath != null;

  Map<String, dynamic> toJson() => {
        'description': description,
        'totalAmount': totalAmount,
        'category': category,
        'date': date.toIso8601String(),
        'splitType': splitType,
        'selectedContacts': selectedContacts,
        'individualAmounts': individualAmounts,
        'individualPercents': individualPercents,
        'billEntries': billEntries
            .map((e) => {
                  'description': e.description,
                  'amount': e.amount,
                  'assignedTo': e.assignedTo,
                  'type': e.type.name,
                })
            .toList(),
        'receiptImagePath': receiptImagePath,
        'currentReceiptId': currentReceiptId,
        'groupId': groupId,
        'groupName': groupName,
        'eventId': eventId,
        'eventName': eventName,
        'friendId': friendId,
        'friendName': friendName,
        'payerId': payerId,
        'payerName': payerName,
        'isMultiplePayers': isMultiplePayers,
        'payerAmounts': payerAmounts,
        'isPersonal': isPersonal,
        'splitExtrasProportionally': splitExtrasProportionally,
        'lastUpdated': lastUpdated.toIso8601String(),
      };

  factory ExpenseDraft.fromJson(Map<String, dynamic> json) {
    return ExpenseDraft(
      description: json['description'] as String? ?? '',
      totalAmount: (json['totalAmount'] as num?)?.toDouble(),
      category: json['category'] as String?,
      date: json['date'] != null
          ? DateTime.tryParse(json['date'] as String)?.toLocal() ??
              DateTime.now()
          : DateTime.now(),
      splitType: json['splitType'] as String? ?? 'equal',
      selectedContacts: (json['selectedContacts'] as List?)
              ?.map((e) => Map<String, dynamic>.from(e as Map))
              .toList() ??
          [],
      individualAmounts: (json['individualAmounts'] as Map?)
              ?.map((k, v) => MapEntry(k.toString(), v.toString())) ??
          {},
      individualPercents: (json['individualPercents'] as Map?)
              ?.map((k, v) => MapEntry(k.toString(), v.toString())) ??
          {},
      billEntries: (json['billEntries'] as List?)?.map((e) {
            final map = Map<String, dynamic>.from(e as Map);
            return BillEntry(
              description: map['description'] as String? ?? '',
              amount: (map['amount'] as num?)?.toDouble() ?? 0.0,
              assignedTo: List<String>.from(map['assignedTo'] as List? ?? []),
              type: BillEntryType.values.firstWhere(
                (t) => t.name == map['type'],
                orElse: () => BillEntryType.item,
              ),
            );
          }).toList() ??
          [],
      receiptImagePath: json['receiptImagePath'] as String?,
      currentReceiptId: json['currentReceiptId'] as int?,
      groupId: json['groupId'] as int?,
      groupName: json['groupName'] as String?,
      eventId: json['eventId'] as int?,
      eventName: json['eventName'] as String?,
      friendId: json['friendId'],
      friendName: json['friendName'] as String?,
      payerId: json['payerId'] as String? ?? 'you',
      payerName: json['payerName'] as String? ?? 'You',
      isMultiplePayers: json['isMultiplePayers'] as bool? ?? false,
      payerAmounts: (json['payerAmounts'] as Map?)?.map(
            (k, v) => MapEntry(k.toString(), (v as num).toDouble()),
          ) ??
          {},
      isPersonal: json['isPersonal'] as bool? ?? false,
      splitExtrasProportionally:
          json['splitExtrasProportionally'] as bool? ?? true,
      lastUpdated: json['lastUpdated'] != null
          ? DateTime.tryParse(json['lastUpdated'] as String)?.toLocal() ??
              DateTime.now()
          : DateTime.now(),
    );
  }
}

class ExpenseDraftService {
  static const String _draftKey = 'shaire_expense_draft';

  /// Saves the draft into local storage. If draft has no meaningful content, it clears the draft.
  static Future<void> saveDraft(ExpenseDraft draft) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!draft.hasContent) {
        await prefs.remove(_draftKey);
        return;
      }
      await prefs.setString(_draftKey, jsonEncode(draft.toJson()));
    } catch (e) {
      LoggerService.warning('Failed to save expense draft: $e');
    }
  }

  /// Retrieves the saved draft from local storage, or null if none exists.
  static Future<ExpenseDraft?> getDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final str = prefs.getString(_draftKey);
      if (str == null || str.isEmpty) return null;

      final json = jsonDecode(str) as Map<String, dynamic>;
      final draft = ExpenseDraft.fromJson(json);
      return draft.hasContent ? draft : null;
    } catch (e) {
      LoggerService.warning('Failed to read expense draft: $e');
      return null;
    }
  }

  /// Clears the cached draft from local storage.
  static Future<void> clearDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_draftKey);
    } catch (e) {
      LoggerService.warning('Failed to clear expense draft: $e');
    }
  }

  /// Returns true if an active draft with content exists.
  static Future<bool> hasDraft() async {
    final draft = await getDraft();
    return draft != null && draft.hasContent;
  }

  static const String _expenseItemsPrefix = 'shaire_expense_items_';

  /// Persists individual bill items for a saved expense so editing can restore them.
  static Future<void> saveBillEntriesForExpense(
      int expenseId, List<BillEntry> entries) async {
    if (expenseId <= 0) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_expenseItemsPrefix$expenseId';
      if (entries.isEmpty) {
        await prefs.remove(key);
        return;
      }
      final encoded = entries
          .map((e) => {
                'description': e.description,
                'amount': e.amount,
                'assignedTo': e.assignedTo,
                'type': e.type.name,
              })
          .toList();
      await prefs.setString(key, jsonEncode(encoded));
    } catch (e) {
      LoggerService.warning('Failed to save bill entries for expense: $e');
    }
  }

  /// Loads persisted individual bill items for a saved expense.
  static Future<List<BillEntry>> loadBillEntriesForExpense(
      int expenseId) async {
    if (expenseId <= 0) return [];
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_expenseItemsPrefix$expenseId');
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((item) {
        final m = item as Map<String, dynamic>;
        final typeStr = m['type'] as String? ?? 'item';
        final type = BillEntryType.values.firstWhere(
          (t) => t.name == typeStr,
          orElse: () => BillEntryType.item,
        );
        return BillEntry(
          description: m['description'] as String? ?? '',
          amount: (m['amount'] as num?)?.toDouble() ?? 0.0,
          assignedTo: List<String>.from(m['assignedTo'] ?? []),
          type: type,
        );
      }).toList();
    } catch (e) {
      LoggerService.warning('Failed to load bill entries for expense: $e');
      return [];
    }
  }
}
