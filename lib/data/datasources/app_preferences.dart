import 'package:shared_preferences/shared_preferences.dart';

/// Small cross-session preferences, as opposed to [FavoritesDatasource] which
/// stores the user's saved routes.
class AppPreferences {
  static const _lastCityKey = 'last_selected_city_id';
  static const _searchedBeforeKey = 'has_searched_before';

  /// Id of the city selected in the previous session, or null if never chosen.
  Future<int?> lastCityId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_lastCityKey);
  }

  Future<void> setLastCityId(int cityId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_lastCityKey, cityId);
  }

  /// Whether the user has ever run a journey search.
  ///
  /// Used to decide whether it is worth spending startup time building the
  /// route index before they ask for one.
  Future<bool> hasSearchedBefore() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_searchedBeforeKey) ?? false;
  }

  Future<void> markSearched() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_searchedBeforeKey, true);
  }
}
