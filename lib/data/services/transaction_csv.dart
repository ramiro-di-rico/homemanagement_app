import 'package:home_management_app/domain/models/category.dart';
import 'package:home_management_app/domain/models/transaction.dart';

/// Reads and writes transactions in the CSV layout the backend import
/// (`TransactionCsvParser`) and export (`TransactionExporterModel`) use:
///
///   Id;Name;Amount;Date;TransactionType;CategoryId;CategoryName;AccountId
///
/// The backend splits rows on the delimiter with no quoting support, so values
/// are sanitized instead of quoted. Use the user's `csvDelimiter` setting when
/// the file is meant for the backend import, since that is what it splits on.
class TransactionCsv {
  static const String defaultDelimiter = ';';
  static const List<String> columns = [
    'Id',
    'Name',
    'Amount',
    'Date',
    'TransactionType',
    'CategoryId',
    'CategoryName',
    'AccountId',
  ];

  static String header({String delimiter = defaultDelimiter}) =>
      columns.join(delimiter);

  static String encode(Iterable<TransactionModel> transactions,
      {String delimiter = defaultDelimiter}) {
    final buffer = StringBuffer(header(delimiter: delimiter))..write('\n');
    for (final transaction in transactions) {
      buffer
        ..write(encodeRow(transaction, delimiter: delimiter))
        ..write('\n');
    }
    return buffer.toString();
  }

  /// Ids are left empty: the rows describe transactions to create.
  static String encodeRow(TransactionModel transaction,
          {String delimiter = defaultDelimiter}) =>
      [
        '',
        _sanitize(transaction.name, delimiter),
        transaction.amount.toString(),
        _formatDate(transaction.date),
        // The backend enum is Income/Expense, not Income/Outcome.
        transaction.isIncome() ? 'Income' : 'Expense',
        transaction.categoryId > 0 ? transaction.categoryId.toString() : '',
        _sanitize(transaction.categoryName, delimiter),
        transaction.accountId.toString(),
      ].join(delimiter);

  /// Parses [content] into transactions with id 0. A row's category is matched
  /// by id first and by name second, the same fallback order as the backend.
  /// Rows that cannot be parsed are reported in [TransactionCsvResult.errors]
  /// instead of failing the whole file.
  static TransactionCsvResult decode(String content,
      {required List<CategoryModel> categories,
      String delimiter = defaultDelimiter}) {
    final transactions = <TransactionModel>[];
    final errors = <TransactionCsvRowError>[];
    final lines = content
        .replaceAll('\r\n', '\n')
        .split('\n')
        .asMap()
        .entries
        .skip(1) // header
        .where((e) => e.value.trim().isNotEmpty);

    for (final entry in lines) {
      final rowNumber = entry.key + 1;
      try {
        transactions.add(_decodeRow(entry.value, delimiter, categories));
      } on FormatException catch (e) {
        errors.add(TransactionCsvRowError(rowNumber, e.message));
      }
    }
    return TransactionCsvResult(transactions, errors);
  }

  static TransactionModel _decodeRow(
      String line, String delimiter, List<CategoryModel> categories) {
    final values = line.split(delimiter).map((v) => v.trim()).toList();
    if (values.length < columns.length) {
      throw FormatException(
          'Expected ${columns.length} columns, found ${values.length}.');
    }

    final name = values[1];
    if (name.isEmpty) throw FormatException('Name is empty.');

    final amount = double.tryParse(values[2]);
    if (amount == null) throw FormatException('Invalid amount "${values[2]}".');

    final date = DateTime.tryParse(values[3]);
    if (date == null) throw FormatException('Invalid date "${values[3]}".');

    final type = switch (values[4]) {
      'Income' => TransactionType.Income,
      'Expense' || 'Outcome' => TransactionType.Outcome,
      _ => throw FormatException('Invalid transaction type "${values[4]}".'),
    };

    final categoryId = int.tryParse(values[5]);
    final categoryName = values[6];
    final category = categories.where((c) => c.id == categoryId).firstOrNull ??
        categories.where((c) => c.name == categoryName).firstOrNull;
    if (category == null) {
      throw FormatException('No category matches "$categoryName".');
    }

    final accountId = int.tryParse(values[7]);
    if (accountId == null || accountId <= 0) {
      throw FormatException('Invalid account id "${values[7]}".');
    }

    return TransactionModel(
        0, accountId, category.id, name, amount, date, type,
        categoryName: category.name);
  }

  static String _sanitize(String value, String delimiter) => value
      .replaceAll(delimiter, ' ')
      .replaceAll('\r', ' ')
      .replaceAll('\n', ' ')
      .trim();

  static String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

class TransactionCsvResult {
  final List<TransactionModel> transactions;
  final List<TransactionCsvRowError> errors;

  TransactionCsvResult(this.transactions, this.errors);

  bool get hasErrors => errors.isNotEmpty;
}

class TransactionCsvRowError {
  /// 1-based line number in the file, header included.
  final int row;
  final String message;

  TransactionCsvRowError(this.row, this.message);

  @override
  String toString() => 'Row $row: $message';
}
