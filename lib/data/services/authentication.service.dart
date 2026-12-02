import 'package:home_management_app/domain/models/user.dart';
import 'package:home_management_app/data/services/platform/platform_context.dart';
import 'package:home_management_app/data/repositories/user.repository.dart';
import 'package:local_auth/local_auth.dart';
import 'package:home_management_app/ui/features/authentication/view_models/user-view-model.dart';
import 'package:home_management_app/data/services/identity.service.dart';
import 'package:home_management_app/data/services/cryptography.service.dart';
import 'package:home_management_app/data/services/error_notifier_service.dart';
import 'package:home_management_app/data/services/logger_wrapper.dart';
import 'package:home_management_app/data/services/platform/platform_type.dart';

class AuthenticationService {
  CryptographyService _cryptographyService;
  UserRepository _userRepository;
  late IdentityService _identityService;
  PlatformContext _platformContext;
  final LocalAuthentication _localAuth = LocalAuthentication();
  final NotifierService _notifierService;
  bool _isBiometricEnabled = false;
  late LoggerWrapper? _logger;
  final List<void Function()> _logoutListeners = [];
  UserModel? user;

  AuthenticationService(this._cryptographyService, this._userRepository, this._platformContext, this._notifierService, LoggerWrapper? logger) {
    _logger = logger;
    _identityService = IdentityService(_logger);
  }

  bool isAuthenticating = false;

  Future<bool> init() async {
    try {
      _logger?.i('Initializing authentication service...');
      this.user = await this._userRepository.load();

      _logger?.i('Checking if can auto authenticate...');
      if (!canAutoAuthenticate()) return false;

      _logger?.i('Checking if is authenticated...');
      if (isAuthenticated()) {
        _logger?.i('User is already authenticated');
        bool refreshed = await refreshToken();
        if (refreshed) return true;
      }

      _logger?.i('Token expired or refresh failed, attempting auto authentication...');
      if (_platformContext.getPlatformType() == PlatformType.Mobile) {
        _logger?.i('Checking if biometric is enabled...');
        _isBiometricEnabled =
            await _localAuth.isDeviceSupported() && await _localAuth.canCheckBiometrics;
        if (_isBiometricEnabled) {
          _logger?.i('Biometric is enabled, authenticating...');
          return await biometricsAuthenticate();
        }
      }

      _logger?.i('Attempting auto authentication with stored credentials...');
      return await autoAuthenticate();
    } on Exception catch (e) {
      _logger?.e('Error during auth init: $e');
      return false;
    }
  }

  bool canAutoAuthenticate() {
    return user != null;
  }

  bool isAuthenticated() {
    var currentUtcDate = DateTime.now().toUtc();

    if (user == null) return false;

    return user!.expirationDate.isAfter(currentUtcDate);
  }

  Future<bool> biometricsAuthenticate() async {
    _logger?.i('Authenticating using biometrics...');
    try {
      var biometricAuthenticated = await _localAuth.authenticate(
          localizedReason: 'Scan your fingerprint to authenticate');

      if (biometricAuthenticated) {
        bool refreshed = await refreshToken();
        if (refreshed) return true;

        // If refresh failed after biometric, try full auto authenticate
        return await autoAuthenticate();
      }
    } catch (e) {
      _logger?.e('Error during biometric authentication: $e');
    }

    return false;
  }

  Future<bool> autoAuthenticate(){
    return _authenticateImpl(user!.email, user!.password);
  }

  String getUserToken() => user!.token;

  Future<bool> authenticate(UserViewModel userViewModel) async {
    var pass = await _cryptographyService.encryptToAES(userViewModel.password);

    return await _authenticateImpl(userViewModel.email, pass);
  }

  Future<bool> completeTwoFactorAuthentication(String code) async {
    var result = await _identityService.completeTwoFactorAuthentication(user!.username, code);
    if (result != null) {
      user = result;
      _userRepository.store(user!);
      return true;
    }

    return false;
  }

  Future<bool> refreshToken() async {
    try {
      var user = await _identityService.refreshToken(this.user);
      if (user != null) {
        this.user = user;
        _logger?.i('Token refresh succeeded, storing user');
        this._userRepository.store(user);
        return true;
      }
    } catch (e) {
      _logger?.e('Error refreshing token: $e');
    }

    _logger?.i('Token refresh failed');
    return false;
  }

  Future<bool> _authenticateImpl(String email, String password) async {
    try {
      isAuthenticating = true;

      _logger?.i('Authenticating...');
      user = isEmailAuthenticationType(email)
          ? await _identityService.internalAuthenticate(email, password)
        : await _identityService.internalAuthenticateV2(email, password);

      if (user == null) {
      _logger?.i('Authentication failed');
      return false;
    }
      _logger?.i('Authentication succeeded, storing user');
      this._userRepository.store(user!);
      return user?.twoFactorRequired == false;
    } on Exception catch (e) {
      _logger?.e(e);
      return false;
    }
    finally {
      isAuthenticating = false;
    }
  }

  Future<bool> register(String email, String password, [String language = 'en']) async {
    var pass = await _cryptographyService.encryptToAES(password);

    var result = await _identityService.register(email, pass, language);

    return result;
  }

  /// [listener] runs at the start of [logout], while [user] is still set, so
  /// it can clean up data that belongs to the user signing out.
  void addLogoutListener(void Function() listener) {
    _logoutListeners.add(listener);
  }

  void logout() {
    for (final listener in _logoutListeners) {
      try {
        listener();
      } catch (e) {
        _logger?.e('Error in logout listener: $e');
      }
    }
    this.user = null;
    this._userRepository.clear();
  }

  isEmailAuthenticationType(String email) {
    return email.contains('@');
  }
}
