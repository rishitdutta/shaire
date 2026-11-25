import 'dart:io';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../database/expense.dart';
import '../providers/expense_provider.dart';
import '../providers/group_provider.dart';

class CsvExportResult {
  final String filePath;
  final String csvContent;
  final int rowCount;

  const CsvExportResult({
    required this.filePath,
    required this.csvContent,
    required this.rowCount,
  });
}

class DataExportService {
  static String _escapeCsv(dynamic value) {
    final str = (value ?? '').toString();
    if (str.contains(',') ||
        str.contains('"') ||
        str.contains('\n') ||
        str.contains('\r')) {
      return '"${str.replaceAll('"', '""')}"';
    }
    return str;
  }

  /// Exports all expenses (including settlements) for the current user to a
  /// `.csv` file in Downloads (or app documents directory) and returns the path
  /// and CSV text.
  static Future<CsvExportResult> exportExpensesToCsv({
    required ExpenseProvider expenseProvider,
    required GroupProvider groupProvider,
  }) async {
    await Future.wait([
      expenseProvider.fetchExpenses(force: true),
      groupProvider.fetchGroups(force: true),
    ]);

    final expenses = List<Expense>.from(expenseProvider.expenses)
      ..sort((a, b) => b.date.compareTo(a.date));

    final Map<int, String> groupNames = {
      for (final g in groupProvider.groups)
        g['id'] as int: (g['name'] ?? 'Group').toString(),
    };

    // Also pull any legacy payments rows so nothing is missed.
    final userId = Supabase.instance.client.auth.currentUser?.id;
    List<Map<String, dynamic>> legacyPayments = [];
    if (userId != null) {
      try {
        final res = await Supabase.instance.client
            .from('payments')
            .select('id, from_user_id, to_user_id, amount, currency, payment_date, notes')
            .or('from_user_id.eq.$userId,to_user_id.eq.$userId')
            .order('payment_date', ascending: false);
        legacyPayments = List<Map<String, dynamic>>.from(res);
      } catch (_) {}
    }

    final buffer = StringBuffer();
    buffer.writeln(
      'Type,Date,Description,Category,Amount,Currency,You Paid,Group,Split Type',
    );

    final dateFmt = DateFormat('yyyy-MM-dd HH:mm');
    int rowCount = 0;

    for (final e in expenses) {
      final type = e.splitType == 'settlement' ? 'Settlement' : 'Expense';
      final youPaid = expenseProvider.didCurrentUserPay(e) ? 'Yes' : 'No';
      final groupName =
          e.groupId != null ? (groupNames[e.groupId] ?? 'Group #${e.groupId}') : '';
      buffer.writeln([
        _escapeCsv(type),
        _escapeCsv(dateFmt.format(e.date)),
        _escapeCsv(e.description),
        _escapeCsv(e.categoryName),
        _escapeCsv(e.totalAmount.toStringAsFixed(2)),
        _escapeCsv(e.currency),
        _escapeCsv(youPaid),
        _escapeCsv(groupName),
        _escapeCsv(e.splitType),
      ].join(','));
      rowCount++;
    }

    for (final p in legacyPayments) {
      final rawDate = p['payment_date']?.toString();
      final dt = rawDate != null ? DateTime.tryParse(rawDate) : null;
      final amt = p['amount'] is num
          ? (p['amount'] as num).toDouble()
          : (double.tryParse(p['amount']?.toString() ?? '') ?? 0.0);
      final youPaid = p['from_user_id'] == userId ? 'Yes' : 'No';
      buffer.writeln([
        _escapeCsv('Settlement (Legacy)'),
        _escapeCsv(dt != null ? dateFmt.format(dt) : (rawDate ?? '')),
        _escapeCsv(p['notes'] ?? 'Settlement payment'),
        _escapeCsv('Settlement'),
        _escapeCsv(amt.toStringAsFixed(2)),
        _escapeCsv(p['currency'] ?? 'INR'),
        _escapeCsv(youPaid),
        _escapeCsv(''),
        _escapeCsv('settlement'),
      ].join(','));
      rowCount++;
    }

    Directory? targetDir;
    try {
      targetDir = await getDownloadsDirectory();
    } catch (_) {}
    targetDir ??= await getApplicationDocumentsDirectory();

    final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final file = File('${targetDir.path}/shaire_export_$stamp.csv');
    final csvText = buffer.toString();
    await file.writeAsString(csvText);

    return CsvExportResult(
      filePath: file.path,
      csvContent: csvText,
      rowCount: rowCount,
    );
  }
}
