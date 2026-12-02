import 'package:flutter_test/flutter_test.dart';
import 'package:home_management_app/data/repositories/user.repository.dart';
import 'package:home_management_app/data/services/authentication.service.dart';
import 'package:home_management_app/data/services/cryptography.service.dart';
import 'package:home_management_app/data/services/error_notifier_service.dart';
import 'package:home_management_app/data/services/platform/platform_context.dart';
import 'package:home_management_app/domain/models/user.dart';

class _FakePlatform extends Fake implements PlatformContext {}

void main() {
  test('logout listeners run while the user is still signed in', () {
    final service = AuthenticationService(CryptographyService(),
        UserRepository(), _FakePlatform(), NotifierService(), null);
    service.user =
        UserModel('ana@test.com', 'ana', '', '', '', DateTime.now(), false);
    String? seenUser;
    service.addLogoutListener(() => seenUser = service.user?.username);

    service.logout();

    expect(seenUser, 'ana');
    expect(service.user, isNull);
  });

  test('a failing logout listener does not block logout', () {
    final service = AuthenticationService(CryptographyService(),
        UserRepository(), _FakePlatform(), NotifierService(), null);
    service.user =
        UserModel('ana@test.com', 'ana', '', '', '', DateTime.now(), false);
    service.addLogoutListener(() => throw Exception('boom'));

    service.logout();

    expect(service.user, isNull);
  });
}
