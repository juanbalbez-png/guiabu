import '../../domain/repositories/preferences_repository.dart';
import '../datasources/app_preferences.dart';

class PreferencesRepositoryImpl implements PreferencesRepository {
  final AppPreferences _prefs;

  PreferencesRepositoryImpl(this._prefs);

  @override
  Future<int?> lastCityId() => _prefs.lastCityId();

  @override
  Future<void> setLastCityId(int cityId) => _prefs.setLastCityId(cityId);

  @override
  Future<bool> hasSearchedBefore() => _prefs.hasSearchedBefore();

  @override
  Future<void> markSearched() => _prefs.markSearched();
}
