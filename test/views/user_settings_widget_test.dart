import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:home_management_app/data/repositories/currency.repository.dart';
import 'package:home_management_app/data/repositories/identity_user_repository.dart';
import 'package:home_management_app/data/services/error_notifier_service.dart';
import 'package:home_management_app/data/services/user-settings-service.dart';
import 'package:home_management_app/domain/models/currency.dart';
import 'package:home_management_app/domain/models/user-settings.dart';
import 'package:home_management_app/l10n/app_localizations.dart';
import 'package:home_management_app/ui/features/settings/views/settings-widgets/user-settings-widget.dart';

class _FakeUserSettingsService implements UserSettingsService {
  UserSettings settings;
  UserSettings? lastUpdatedSettings;

  _FakeUserSettingsService(this.settings);

  @override
  Future<UserSettings> fetchUserSettings() async => settings;

  @override
  Future update(UserSettings userSettings) async {
    lastUpdatedSettings = userSettings;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCurrencyRepository extends ChangeNotifier
    implements CurrencyRepository {
  @override
  List<CurrencyModel> get currencies => [
        CurrencyModel(1, 'ARS', 1.0),
        CurrencyModel(2, 'USD', 1000.0),
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeIdentityUserRepository extends ChangeNotifier
    implements IdentityUserRepository {
  @override
  ThemeMode get themeMode => ThemeMode.system;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNotifierService extends ChangeNotifier implements NotifierService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() async {
    await GetIt.I.reset();
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  testWidgets('displays and toggles autoCreateCounterpartTransaction',
      (tester) async {
    final fakeService = _FakeUserSettingsService(
      UserSettings(
        ',',
        'ARS',
        BackupFrequency.weekly,
        autoCreateCounterpartTransaction: false,
      ),
    );

    GetIt.I.registerSingleton<UserSettingsService>(fakeService);
    GetIt.I.registerSingleton<CurrencyRepository>(_FakeCurrencyRepository());
    GetIt.I.registerSingleton<IdentityUserRepository>(
        _FakeIdentityUserRepository());
    GetIt.I.registerSingleton<NotifierService>(_FakeNotifierService());

    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: UserSettingsWidget(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Auto-create Counterpart Transaction'), findsOneWidget);
    final switchFinder = find.byType(Switch);
    expect(switchFinder, findsOneWidget);
    expect(tester.widget<Switch>(switchFinder).value, isFalse);

    await tester.tap(switchFinder);
    await tester.pumpAndSettle();

    expect(tester.widget<Switch>(switchFinder).value, isTrue);
    expect(fakeService.lastUpdatedSettings, isNotNull);
    expect(
      fakeService.lastUpdatedSettings!.autoCreateCounterpartTransaction,
      isTrue,
    );
  });
}
