import 'dart:convert';
import 'dart:io';

class NominatimPlace {
  final String displayName;
  final String shortName;
  final String address;
  final double lat;
  final double lng;
  final String type;

  const NominatimPlace({
    required this.displayName,
    required this.shortName,
    required this.address,
    required this.lat,
    required this.lng,
    required this.type,
  });

  factory NominatimPlace.fromJson(Map<String, dynamic> json) {
    final display = json['display_name'] as String? ?? '';
    final parts = display.split(',').map((s) => s.trim()).toList();
    final short = parts.isNotEmpty ? parts.first : display;
    final addr = parts.length > 1 ? parts.sublist(1).join(', ') : '';

    return NominatimPlace(
      displayName: display,
      shortName: short,
      address: addr,
      lat: double.tryParse(json['lat']?.toString() ?? '') ?? 0,
      lng: double.tryParse(json['lon']?.toString() ?? '') ?? 0,
      type: json['type'] as String? ?? '',
    );
  }
}

class NominatimService {
  NominatimService._();

  /// Searches Nominatim for places matching [query], biased toward
  /// the given city center coordinates.
  ///
  /// Returns an empty list on any error.
  static Future<List<NominatimPlace>> search(
    String query, {
    double? centerLat,
    double? centerLng,
    double radiusDeg = 0.15,
  }) async {
    if (query.trim().isEmpty) return [];

    try {
      final params = <String, String>{
        'q': query,
        'format': 'json',
        'limit': '8',
        'countrycodes': 'bo',
        'bounded': '1',
      };

      if (centerLat != null && centerLng != null) {
        final west = centerLng - radiusDeg;
        final east = centerLng + radiusDeg;
        final south = centerLat - radiusDeg;
        final north = centerLat + radiusDeg;
        params['viewbox'] = '$west,$north,$east,$south';
      }

      final uri = Uri.https(
        'nominatim.openstreetmap.org',
        '/search',
        params,
      );

      final client = HttpClient();
      try {
        final request = await client.getUrl(uri);
        request.headers.set('User-Agent', 'GuiaBu/1.0');
        final response = await request.close();

        if (response.statusCode != 200) return [];

        final body = await response.transform(utf8.decoder).join();
        final List<dynamic> data = json.decode(body) as List<dynamic>;

        return data
            .whereType<Map<String, dynamic>>()
            .map(NominatimPlace.fromJson)
            .toList();
      } finally {
        client.close();
      }
    } catch (_) {
      return [];
    }
  }
}
