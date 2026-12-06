import '../services/num_parse.dart';

/// One person's side of one expense (a row of `expense_participants`).
class ParticipantRow {
  const ParticipantRow({
    required this.expenseId,
    this.userId,
    this.customFriendId,
    this.shareAmount = 0,
    this.paidAmount = 0,
  });

  final int expenseId;
  final String? userId;
  final String? customFriendId;
  final double shareAmount;
  final double paidAmount;

  /// The id this person is known by: the account id, else the custom friend's.
  String? get personId {
    final u = userId;
    if (u != null && u.isNotEmpty) return u;
    final c = customFriendId;
    return (c != null && c.isNotEmpty) ? c : null;
  }

  factory ParticipantRow.fromJson(Map<String, dynamic> json) => ParticipantRow(
        expenseId: (json['expense_id'] as num).toInt(),
        userId: json['user_id']?.toString(),
        customFriendId: json['custom_friend_id']?.toString(),
        shareAmount: asDouble(json['share_amount']),
        paidAmount: asDouble(json['paid_amount']),
      );
}

/// The money fields of an expense that balances depend on.
class ExpenseAmount {
  const ExpenseAmount(
      {required this.id, required this.totalAmount, this.currency});

  final int id;
  final double totalAmount;

  /// Null or empty means "the user's home currency".
  final String? currency;

  factory ExpenseAmount.fromJson(Map<String, dynamic> json) => ExpenseAmount(
        id: (json['id'] as num).toInt(),
        totalAmount: asDouble(json['total_amount']),
        currency: json['currency']?.toString(),
      );
}

/// A settlement payment (a row of `payments`).
class PaymentRow {
  const PaymentRow({
    required this.fromUserId,
    required this.toUserId,
    required this.amount,
    this.currency,
  });

  final String? fromUserId;
  final String? toUserId;
  final double amount;
  final String? currency;

  factory PaymentRow.fromJson(Map<String, dynamic> json) => PaymentRow(
        fromUserId: json['from_user_id']?.toString(),
        toUserId: json['to_user_id']?.toString(),
        amount: asDouble(json['amount']),
        currency: json['currency']?.toString(),
      );
}
