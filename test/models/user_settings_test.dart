import 'package:flutter_test/flutter_test.dart';
import 'package:home_management_app/domain/models/user-settings.dart';

void main() {
  group('UserSettings JSON serialization', () {
    test('fromJson reads autoCreateCounterpartTransaction when true', () {
      final settings = UserSettings.fromJson({
        'csvDelimiter': ',',
        'currency': 'ARS',
        'backupFrequency': 0,
        'autoCreateCounterpartTransaction': true,
      });

      expect(settings.csvDelimiter, ',');
      expect(settings.currency, 'ARS');
      expect(settings.backupFrequency, BackupFrequency.weekly);
      expect(settings.autoCreateCounterpartTransaction, isTrue);
    });

    test('fromJson defaults autoCreateCounterpartTransaction to false when missing', () {
      final settings = UserSettings.fromJson({
        'csvDelimiter': ';',
        'currency': 'USD',
        'backupFrequency': 1,
      });

      expect(settings.backupFrequency, BackupFrequency.monthly);
      expect(settings.autoCreateCounterpartTransaction, isFalse);
    });

    test('toJson includes autoCreateCounterpartTransaction', () {
      final settings = UserSettings(
        ',',
        'ARS',
        BackupFrequency.weekly,
        autoCreateCounterpartTransaction: true,
      );

      final json = settings.toJson();

      expect(json['csvDelimiter'], ',');
      expect(json['currency'], 'ARS');
      expect(json['backupFrequency'], 0);
      expect(json['autoCreateCounterpartTransaction'], true);
    });
  });
}
