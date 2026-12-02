import 'package:flutter_test/flutter_test.dart';
import 'package:home_management_app/data/repositories/account.repository.dart';
import 'package:home_management_app/data/repositories/pending_transaction_repository.dart';
import 'package:home_management_app/data/services/error_notifier_service.dart';
import 'package:home_management_app/data/services/transaction.service.dart';
import 'package:home_management_app/data/services/transaction_csv.dart';
import 'package:home_management_app/domain/models/account.dart';
import 'package:home_management_app/domain/models/category.dart';
import 'package:home_management_app/domain/models/transaction.dart';

class _MemoryStore implements PendingTransactionStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String user) async => values[user];

  @override
  Future<void> write(String user, String value) async => values[user] = value;

  @override
  Future<void> remove(String user) async => values.remove(user);
}

class _FakeTransactionService extends Fake implements TransactionService {
  final List<List<TransactionModel>> bulkCalls = [];
  Object? error;

  @override
  Future<List<AccountModel>> bulkAdd(List<TransactionModel> transactions) async {
    if (error != null) throw error!;
    bulkCalls.add(transactions);
    return [];
  }
}

class _FakeAccountRepository extends Fake implements AccountRepository {
  @override
  setBalances(List<AccountModel> targetAccounts) {}
}

final _groceries = CategoryModel(5, 1, 'Groceries', '', true, true, '');
final _salary = CategoryModel(9, 1, 'Salary', '', true, true, '');

TransactionModel _transaction(String name, double amount,
        {TransactionType type = TransactionType.Outcome, int categoryId = 5}) =>
    TransactionModel(0, 3, categoryId, name, amount, DateTime(2026, 11, 20), type,
        categoryName: categoryId == 5 ? 'Groceries' : 'Salary');

void main() {
  late _MemoryStore store;
  late _FakeTransactionService service;
  String? signedInUser;

  PendingTransactionRepository newRepository() => PendingTransactionRepository(
      transactionService: service,
      accountRepository: _FakeAccountRepository(),
      notifierService: NotifierService(),
      currentUser: () => signedInUser,
      store: store);

  setUp(() {
    store = _MemoryStore();
    service = _FakeTransactionService();
    signedInUser = 'ana';
  });

  group('PendingTransactionRepository', () {
    test('persists drafts across instances', () async {
      await newRepository().add(_transaction('Milk', 2.5));

      final reloaded = newRepository();
      await reloaded.load();

      expect(reloaded.count, 1);
      expect(reloaded.pending.single.transaction.name, 'Milk');
      expect(reloaded.pending.single.transaction.categoryName, 'Groceries');
    });

    test('pendingDelta adds income and subtracts expenses', () async {
      final repository = newRepository();
      await repository.add(_transaction('Milk', 2.5));
      await repository.add(_transaction('Pay', 100,
          type: TransactionType.Income, categoryId: 9));

      expect(repository.pendingDelta(3), 97.5);
      expect(repository.pendingDelta(4), 0);
    });

    test('commit sends valid drafts and keeps invalid ones pending', () async {
      final repository = newRepository();
      await repository.add(_transaction('Milk', 2.5));
      await repository.add(_transaction('', 1));

      final result = await repository.commit();

      expect(result.committed, 1);
      expect(result.skipped.single.transaction.name, '');
      expect(service.bulkCalls.single.single.name, 'Milk');
      expect(repository.count, 1);
    });

    test('commit keeps everything pending when the request fails', () async {
      final repository = newRepository();
      await repository.add(_transaction('Milk', 2.5));
      service.error = Exception('offline');

      await expectLater(repository.commit(), throwsException);

      expect(repository.count, 1);
    });

    test('each user only sees their own drafts', () async {
      final repository = newRepository();
      await repository.add(_transaction('Milk', 2.5));

      signedInUser = 'bruno';
      await repository.load();
      expect(repository.count, 0);
      await repository.add(_transaction('Bread', 1));

      signedInUser = 'ana';
      await repository.load();
      expect(repository.pending.single.transaction.name, 'Milk');
    });

    test('discardForLogout deletes only the signed-out user\'s drafts',
        () async {
      final repository = newRepository();
      await repository.add(_transaction('Milk', 2.5));
      signedInUser = 'bruno';
      await repository.add(_transaction('Bread', 1));

      await repository.discardForLogout();

      expect(repository.count, 0);
      expect(store.values.keys, ['ana']);
    });

    test('load fails when nobody is signed in', () async {
      signedInUser = null;

      await expectLater(newRepository().load(), throwsStateError);
    });

    test('a CSV export imports back as the same drafts', () async {
      final source = newRepository();
      await source.add(_transaction('Milk', 2.5));
      await source.add(_transaction('Pay', 100,
          type: TransactionType.Income, categoryId: 9));
      final csv = await source.exportCsv();

      store = _MemoryStore();
      final target = newRepository();
      final result =
          await target.importCsv(csv, categories: [_groceries, _salary]);

      expect(result.hasErrors, false);
      expect(target.pending.map((p) => p.transaction.name), ['Milk', 'Pay']);
      expect(target.pendingDelta(3), 97.5);
    });
  });

  group('TransactionCsv', () {
    test('writes the columns the backend import reads', () {
      final csv = TransactionCsv.encode([_transaction('Milk', 2.5)]);

      expect(csv.split('\n')[0],
          'Id;Name;Amount;Date;TransactionType;CategoryId;CategoryName;AccountId');
      // The backend reads the category name from column 6 and the type as
      // Income/Expense.
      expect(csv.split('\n')[1], ';Milk;2.5;2026-11-20;Expense;5;Groceries;3');
    });

    test('strips the delimiter from names', () {
      final row = TransactionCsv.encodeRow(_transaction('Milk; whole', 1));

      expect(row.split(';').length, TransactionCsv.columns.length);
    });

    test('falls back to the category name when the id is unknown', () {
      final result = TransactionCsv.decode(
          'header\n;Milk;2.5;2026-11-20;Expense;999;Groceries;3\n',
          categories: [_groceries]);

      expect(result.transactions.single.categoryId, 5);
    });

    test('reports bad rows without dropping good ones', () {
      final result = TransactionCsv.decode(
          'header\n'
          ';Milk;2.5;2026-11-20;Expense;5;Groceries;3\n'
          ';Bread;abc;2026-11-20;Expense;5;Groceries;3\n'
          ';Wine;8;2026-11-20;Expense;;Drinks;3\n',
          categories: [_groceries]);

      expect(result.transactions.single.name, 'Milk');
      expect(result.errors.map((e) => e.row), [3, 4]);
    });
  });
}
