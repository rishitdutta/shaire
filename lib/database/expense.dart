import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import '../services/logger_service.dart';
import '../models/expense_category.dart';

class Expense {
  final int id;
  final String description;
  final double totalAmount;
  final String currency;
  final DateTime date;
  final String createdBy;
  final String? updatedBy;
  final int? groupId;
  final int? eventId;
  final int? categoryId;
  final String? receiptImageUrl;
  final String splitType;

  /// 'expense' or 'settlement'; null when the database predates the column.
  final String? kind;
  final DateTime createdAt;
  final DateTime updatedAt;

  Expense({
    required this.id,
    required this.description,
    required this.totalAmount,
    required this.currency,
    required this.date,
    required this.createdBy,
    this.updatedBy,
    this.groupId,
    this.eventId,
    this.categoryId,
    this.receiptImageUrl,
    required this.splitType,
    this.kind,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Expense.fromJson(Map<String, dynamic> json) {
    return Expense(
      id: json['id'] ?? 0,
      description: json['description'] ?? '',
      totalAmount: (json['total_amount'] ?? 0.0).toDouble(),
      currency: json['currency'] ?? 'INR',
      date: json['date'] != null
          ? DateTime.parse(json['date']).toLocal()
          : DateTime.now(),
      createdBy: json['created_by'] ?? '',
      updatedBy: json['updated_by']?.toString(),
      groupId: json['group_id'],
      eventId: (json['event_id'] as num?)?.toInt(),
      categoryId: json['category_id'],
      receiptImageUrl: json['receipt_image_url'],
      splitType: json['split_type'] ?? 'equal',
      kind: json['kind']?.toString(),
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at']).toLocal()
          : DateTime.now(),
      updatedAt: json['updated_at'] != null
          ? DateTime.parse(json['updated_at']).toLocal()
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'description': description,
      'total_amount': totalAmount,
      'currency': currency,
      'date': date.toUtc().toIso8601String(),
      'created_by': createdBy,
      if (updatedBy != null) 'updated_by': updatedBy,
      'group_id': groupId,
      if (eventId != null) 'event_id': eventId,
      'category_id': categoryId,
      'receipt_image_url': receiptImageUrl,
      'split_type': splitType,
      if (kind != null) 'kind': kind,
      'created_at': createdAt.toUtc().toIso8601String(),
      'updated_at': updatedAt.toUtc().toIso8601String(),
    };
  }

  // Helper method to format the date in a human-readable way
  String get formattedDate => DateFormat('MMM dd, yyyy').format(date);

  static const String kindExpense = 'expense';
  static const String kindSettlement = 'settlement';

  /// Whether this expense records a settle-up payment.
  bool get isSettlement => isSettlementRecord(toJson());

  /// Settlements carry `kind = 'settlement'` (see
  /// `database/migrations/20261209_settlement_kind_and_balances.sql`). Rows
  /// from a database without that column fall back to the old markers: the
  /// `'settlement'` split type or the "Settlement — " description prefix.
  static bool isSettlementRecord(Map<String, dynamic> row) {
    final kind = row['kind']?.toString();
    if (kind != null && kind.isNotEmpty) return kind == kindSettlement;
    final split = row['split_type']?.toString();
    final desc = row['description']?.toString() ?? '';
    return split == 'settlement' || desc.startsWith('Settlement — ');
  }

  // Helper method to get category name
  String get categoryName => ExpenseCategory.fromId(categoryId).label;
}

class ExpenseService {
  final SupabaseClient supabase = Supabase.instance.client;

  /// Fetch an expense by ID
  Future<Expense?> fetchExpense(int id) async {
    try {
      final response = await supabase
          .from('expenses')
          .select('*')
          .eq('id', id)
          .maybeSingle(); // Fetch single or return null

      if (response == null) {
        LoggerService.warning('Expense not found');
        return null;
      }
      return Expense.fromJson(response);
    } catch (error) {
      LoggerService.error('Error fetching expense: $error');
      return null;
    }
  }

  /// Create a new expense
  Future<bool> createExpense(Expense expense) async {
    try {
      await supabase.from('expenses').insert(expense.toJson());
      LoggerService.info('Expense created successfully');
      return true;
    } catch (error) {
      LoggerService.error('Error creating expense: $error');
      return false;
    }
  }

  /// Update an existing expense
  Future<bool> updateExpense(Expense expense) async {
    try {
      await supabase
          .from('expenses')
          .update(expense.toJson())
          .eq('id', expense.id);

      LoggerService.info('Expense updated successfully');
      return true;
    } catch (error) {
      LoggerService.error('Error updating expense: $error');
      return false;
    }
  }

  /// Delete an expense by ID
  Future<bool> deleteExpense(int id) async {
    try {
      await supabase.from('expenses').delete().eq('id', id);
      LoggerService.info('Expense deleted successfully');
      return true;
    } catch (error) {
      LoggerService.error('Error deleting expense: $error');
      return false;
    }
  }
}
