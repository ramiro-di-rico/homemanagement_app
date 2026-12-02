import 'package:home_management_app/domain/models/transaction.dart';

/// A transaction saved on this device that has not been sent to the backend.
/// [localId] identifies the draft, since every unsent transaction has id 0.
class PendingTransaction {
  final String localId;
  final DateTime createdAt;
  TransactionModel transaction;

  PendingTransaction(this.localId, this.transaction, {DateTime? createdAt})
      : createdAt = createdAt ?? DateTime.now();

  factory PendingTransaction.fromJson(Map<String, dynamic> json) =>
      PendingTransaction(
        json['localId'],
        TransactionModel.fromJson(json['transaction']),
        createdAt: DateTime.parse(json['createdAt']),
      );

  Map<String, dynamic> toJson() => {
        'localId': localId,
        'createdAt': createdAt.toIso8601String(),
        // TransactionModel.toJson omits categoryName, but fromJson needs it.
        'transaction': {
          ...transaction.toJson(),
          'categoryName': transaction.categoryName,
        },
      };
}
