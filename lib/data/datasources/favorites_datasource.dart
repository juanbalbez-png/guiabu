import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class FavoriteRoute {
  final String fromStopId;
  final String toStopId;
  final String fromName;
  final String toName;
  final DateTime savedAt;

  FavoriteRoute({
    required this.fromStopId,
    required this.toStopId,
    required this.fromName,
    required this.toName,
    required this.savedAt,
  });

  Map<String, dynamic> toJson() => {
        'fromStopId': fromStopId,
        'toStopId': toStopId,
        'fromName': fromName,
        'toName': toName,
        'savedAt': savedAt.toIso8601String(),
      };

  factory FavoriteRoute.fromJson(Map<String, dynamic> json) => FavoriteRoute(
        fromStopId: json['fromStopId'] as String,
        toStopId: json['toStopId'] as String,
        fromName: json['fromName'] as String,
        toName: json['toName'] as String,
        savedAt: DateTime.parse(json['savedAt'] as String),
      );

  String get key => '${fromStopId}_$toStopId';
}

class FavoritesDatasource {
  String _keyForCity(String cityId) => 'favorites_$cityId';

  Future<List<FavoriteRoute>> getFavorites(String cityId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_keyForCity(cityId)) ?? [];
    return raw
        .map((e) => FavoriteRoute.fromJson(json.decode(e) as Map<String, dynamic>))
        .toList();
  }

  Future<void> addFavorite(String cityId, FavoriteRoute fav) async {
    final favorites = await getFavorites(cityId);
    if (favorites.any((f) => f.key == fav.key)) return;
    favorites.add(fav);
    await _save(cityId, favorites);
  }

  Future<void> removeFavorite(String cityId, String fromStopId, String toStopId) async {
    final favorites = await getFavorites(cityId);
    favorites.removeWhere(
        (f) => f.fromStopId == fromStopId && f.toStopId == toStopId);
    await _save(cityId, favorites);
  }

  Future<bool> isFavorite(String cityId, String fromStopId, String toStopId) async {
    final favorites = await getFavorites(cityId);
    return favorites
        .any((f) => f.fromStopId == fromStopId && f.toStopId == toStopId);
  }

  Future<void> _save(String cityId, List<FavoriteRoute> favorites) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _keyForCity(cityId),
      favorites.map((f) => json.encode(f.toJson())).toList(),
    );
  }
}
