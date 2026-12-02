import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:home_management_app/data/models/pending_transaction.dart';
import 'package:home_management_app/data/repositories/account.repository.dart';
import 'package:home_management_app/data/services/error_notifier_service.dart';
import 'package:home_management_app/data/services/transaction.service.dart';
import 'package:home_management_app/data/services/transaction_csv.dart';
import 'package:home_management_app/domain/models/category.dart';
import 'package:home_management_app/domain/models/transaction.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Where pending transactions are persisted between app runs, one value per
/// user so drafts never show up for someone else signing in on the device.
abstract class PendingTransactionStore {
  Future<String?> read(String user);
  Future<void> write(String user, String value);
  Future<void> remove(String user);
}

class SharedPreferencesPendingTransactionStore
    implements PendingTransactionStore {
  final String keyPrefix;

  SharedPreferencesPendingTransactionStore(
      {this.keyPrefix = 'pendingTransactions'});

  // Identity usernames are case-insensitive.
  String _key(String user) => '$keyPrefix.${user.toLowerCase()}';

  @override
  Future<String?> read(String user) async =>
      (await SharedPreferences.getInstance()).getString(_key(user));

  @override
  Future<void> write(String user, String value) async =>
      (await SharedPreferences.getInstance()).setString(_key(user), value);

  @override
  Future<void> remove(String user) async =>
      (await SharedPreferences.getInstance()).remove(_key(user));
}

/// Holds transactions the user has queued on this device, and sends them to
/// the backend in a single bulk request when the user commits.
///
/// Nothing here touches account balances until [commit] succeeds; use
/// [pendingDelta] to show a projected balance next to the real one.
///
/// Drafts belong to the user [currentUser] returns. The repository reloads
/// when that user changes, and [discardForLogout] deletes them on sign-out.
class PendingTransactionRepository extends ChangeNotifier {
  final TransactionService transactionService;
  final AccountRepository accountRepository;
  final NotifierService notifierService;
  final PendingTransactionStore store;
  final String? Function() currentUser;
  final Uuid _uuid = Uuid();

  final List<PendingTransaction> _pending = [];
  String? _loadedFor;

  PendingTransactionRepository(
      {required this.transactionService,
      required this.accountRepository,
      required this.notifierService,
      required this.currentUser,
      PendingTransactionStore? store})
      : store = store ?? SharedPreferencesPendingTransactionStore();

  List<PendingTransaction> get pending => List.unmodifiable(_pending);

  bool get isEmpty => _pending.isEmpty;

  int get count => _pending.length;

  List<PendingTransaction> forAccount(int accountId) =>
      _pending.where((p) => p.transaction.accountId == accountId).toList();

  /// How much committing would move [accountId]'s balance.
  double pendingDelta(int accountId) => forAccount(accountId).fold(
      0,
      (sum, p) => p.transaction.isIncome()
          ? sum + p.transaction.amount
          : sum - p.transaction.amount);

  /// Loads the current user's drafts, if they aren't loaded already. Throws a
  /// [StateError] when nobody is signed in.
  Future load() async {
    final user = currentUser();
    if (user == null) {
      throw StateError('Pending transactions need a signed-in user.');
    }
    if (_loadedFor == user) return;

    _loadedFor = null;
    _pending.clear();
    final raw = await store.read(user);
    if (raw != null && raw.isNotEmpty) {
      try {
        _pending.addAll((jsonDecode(raw) as List)
            .map((e) => PendingTransaction.fromJson(e)));
      } catch (e) {
        // Rethrow so add/remove/commit fail too, instead of overwriting the
        // unreadable value in the store with an empty list.
        _pending.clear();
        notifierService.notify('Failed to load pending transactions',
            isError: true);
        rethrow;
      }
    }
    _loadedFor = user;
    notifyListeners();
  }

  /// Deletes the signed-out user's drafts from memory and storage. Runs from
  /// [AuthenticationService.logout], before the user is cleared.
  Future<void> discardForLogout() async {
    final user = currentUser() ?? _loadedFor;
    _pending.clear();
    _loadedFor = null;
    notifyListeners();
    if (user == null) return;
    try {
      await store.remove(user);
    } catch (e) {
      // Logout doesn't await this, so an error here would go unhandled.
      notifierService.notify('Failed to discard pending transactions',
          isError: true);
    }
  }

  Future<PendingTransaction> add(TransactionModel transaction) async {
    await load();
    // Store a copy with id 0 so later edits to the form don't leak in.
    final pending = PendingTransaction(_uuid.v4(), transaction.duplicate());
    _pending.add(pending);
    await _persist();
    return pending;
  }

  Future addAll(Iterable<TransactionModel> transactions) async {
    await load();
    _pending.addAll(
        transactions.map((t) => PendingTransaction(_uuid.v4(), t.duplicate())));
    await _persist();
  }

  Future update(String localId, TransactionModel transaction) async {
    await load();
    final pending = _pending.where((p) => p.localId == localId).firstOrNull;
    if (pending == null) return;
    pending.transaction = transaction.duplicate();
    await _persist();
  }

  Future remove(String localId) async {
    await load();
    _pending.removeWhere((p) => p.localId == localId);
    await _persist();
  }

  Future clear() async {
    await load();
    _pending.clear();
    await _persist();
  }

  /// Sends the pending transactions (all of them, or only [localIds]) to the
  /// backend in one bulk request. Drafts that fail [TransactionModel.isValid]
  /// are not sent and stay pending. Committed drafts are removed only after the
  /// request succeeds; on failure everything stays pending and the error is
  /// rethrown for the caller to show.
  Future<PendingCommitResult> commit({Iterable<String>? localIds}) async {
    await load();
    final selected = localIds == null
        ? List.of(_pending)
        : _pending.where((p) => localIds.contains(p.localId)).toList();
    final valid = selected.where((p) => p.transaction.isValid()).toList();
    final invalid = selected.where((p) => !p.transaction.isValid()).toList();

    if (valid.isEmpty) return PendingCommitResult(0, invalid);

    final updatedAccounts = await transactionService
        .bulkAdd(valid.map((p) => p.transaction).toList());
    accountRepository.setBalances(updatedAccounts);

    final committedIds = valid.map((p) => p.localId).toSet();
    _pending.removeWhere((p) => committedIds.contains(p.localId));
    await _persist();

    notifierService.notify('${valid.length} pending transactions committed');
    return PendingCommitResult(valid.length, invalid);
  }

  /// Exports the pending transactions in the CSV import layout, so another
  /// device can load them as pending ([importCsv]) or commit them directly
  /// through the account's "Import transactions" action.
  Future<String> exportCsv(
      {int? accountId, String delimiter = TransactionCsv.defaultDelimiter}) async {
    await load();
    final selected = accountId == null ? _pending : forAccount(accountId);
    return TransactionCsv.encode(selected.map((p) => p.transaction),
        delimiter: delimiter);
  }

  /// Adds the rows of [content] as pending transactions. Valid rows are added
  /// even when other rows fail; the failures are returned for the caller to
  /// show.
  Future<TransactionCsvResult> importCsv(String content,
      {required List<CategoryModel> categories,
      String delimiter = TransactionCsv.defaultDelimiter}) async {
    final result = TransactionCsv.decode(content,
        categories: categories, delimiter: delimiter);
    if (result.transactions.isNotEmpty) await addAll(result.transactions);
    return result;
  }

  Future _persist() async {
    final user = _loadedFor;
    // The user signed out while this change was in flight.
    if (user == null) return;
    await store.write(
        user, jsonEncode(_pending.map((p) => p.toJson()).toList()));
    notifyListeners();
  }
}

class PendingCommitResult {
  final int committed;

  /// Drafts that were selected but not sent because they failed validation.
  final List<PendingTransaction> skipped;

  PendingCommitResult(this.committed, this.skipped);
}
