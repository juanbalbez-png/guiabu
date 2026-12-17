abstract class PreferencesRepository {
  Future<int?> lastCityId();
  Future<void> setLastCityId(int cityId);
  Future<bool> hasSearchedBefore();
  Future<void> markSearched();
}
