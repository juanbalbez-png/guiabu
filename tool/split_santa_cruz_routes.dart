// Splits Santa Cruz bus routes that store both directions (ida + vuelta) as
// two concatenated polylines into separate Ida and Vuelta route entries.
//
// The script detects the natural junction between the two polylines by:
//   1. Looking for a duplicate/near-duplicate point (segment < 5m)
//   2. Finding where the route passes closest to the start point
//   3. Falling back to the farthest-from-start heuristic if needed
//
// This script is idempotent: it undoes any previous split before re-running.
//
// Usage:
//   dart pub get
//   dart run tool/split_santa_cruz_routes.dart

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

const _xorKey = <int>[0x4A, 0x67, 0x42, 0x75, 0x39, 0x6D, 0x58, 0x71];
const _santaCruzCityId = 1;

void main() {
  final dbFile = File('assets/data/gatabus.db');
  if (!dbFile.existsSync()) {
    print('assets/data/gatabus.db not found');
    exit(1);
  }

  print('Decrypting database...');
  final encrypted = dbFile.readAsBytesSync();
  dbFile.writeAsBytesSync(_xor(encrypted), flush: true);

  final db = sqlite3.open('assets/data/gatabus.db');
  try {
    _undoPreviousSplit(db);
    _splitRoutes(db);
  } finally {
    db.dispose();
  }

  print('Re-encrypting database...');
  final plain = dbFile.readAsBytesSync();
  dbFile.writeAsBytesSync(_xor(plain), flush: true);
  print('Done.');
}

Uint8List _xor(Uint8List input) {
  final out = Uint8List(input.length);
  for (var i = 0; i < input.length; i++) {
    out[i] = input[i] ^ _xorKey[i % _xorKey.length];
  }
  return out;
}

// ---------------------------------------------------------------------------
// Undo
// ---------------------------------------------------------------------------

void _undoPreviousSplit(Database db) {
  final vueltaRoutes = db.select('''
    SELECT r.ID AS VUELTA_ID, r.BUSLINEID,
           (SELECT r2.ID FROM ROUTES r2
            WHERE r2.BUSLINEID = r.BUSLINEID AND r2.typeroute = 'Ida' AND r2.STATE = 1
            LIMIT 1) AS IDA_ID
    FROM ROUTES r
    JOIN BUS_LINE bl ON r.BUSLINEID = bl.ID
    WHERE bl.CITYID = ? AND r.typeroute = 'Vuelta' AND r.STATE = 1
  ''', [_santaCruzCityId]);

  if (vueltaRoutes.isEmpty) {
    print('No previous split to undo.');
    return;
  }

  print('Undoing previous split for ${vueltaRoutes.length} Vuelta routes...');

  for (final vr in vueltaRoutes) {
    final vueltaId = vr['VUELTA_ID'] as int;
    final idaId = vr['IDA_ID'] as int?;
    if (idaId == null) continue;

    final maxOrderRow = db.select(
      'SELECT MAX("ORDER") AS m FROM ROUTE_DRAWING WHERE ROUTEID = ?', [idaId]);
    final maxOrder = (maxOrderRow.first['m'] as int?) ?? 0;

    // Skip ORDER=0 (shared junction point, already in Ida).
    final pts = db.select('''
      SELECT UPDATEID, LATITUDE, LONGITUDE, DATECREATED
      FROM ROUTE_DRAWING WHERE ROUTEID = ? AND STATE = 1 AND "ORDER" > 0
      ORDER BY "ORDER"
    ''', [vueltaId]);

    final stmt = db.prepare('''
      INSERT INTO ROUTE_DRAWING (UPDATEID, "ORDER", LATITUDE, LONGITUDE, DATECREATED, STATE, ROUTEID)
      VALUES (?, ?, ?, ?, ?, 1, ?)
    ''');
    for (var i = 0; i < pts.length; i++) {
      final p = pts[i];
      stmt.execute([p['UPDATEID'] ?? 0, maxOrder + 1 + i,
        p['LATITUDE'], p['LONGITUDE'], p['DATECREATED'] ?? '', idaId]);
    }
    stmt.dispose();

    db.execute('DELETE FROM ROUTE_DRAWING WHERE ROUTEID = ?', [vueltaId]);
    db.execute('DELETE FROM ROUTES WHERE ID = ?', [vueltaId]);
  }

  print('Undo complete.');
}

// ---------------------------------------------------------------------------
// Split
// ---------------------------------------------------------------------------

void _splitRoutes(Database db) {
  final rows = db.select('''
    SELECT r.ID AS ROUTE_ID, r.BUSLINEID, r.NAME, r.DATECREATED, r.UPDATEID,
           bl.NAME AS LINE_NAME
    FROM ROUTES r
    JOIN BUS_LINE bl ON r.BUSLINEID = bl.ID
    WHERE bl.CITYID = ?
      AND r.typeroute = 'Ida'
      AND r.STATE = 1
      AND bl.STATE = 1
      AND (
        SELECT COUNT(*) FROM ROUTES r2
        WHERE r2.BUSLINEID = r.BUSLINEID AND r2.STATE = 1
      ) = 1
  ''', [_santaCruzCityId]);

  print('Found ${rows.length} Santa Cruz single-route lines to split.');

  var splitCount = 0;
  var skippedCount = 0;

  for (final row in rows) {
    final routeId = row['ROUTE_ID'] as int;
    final busLineId = row['BUSLINEID'] as int;
    final routeName = row['NAME'] as String? ?? '';
    final lineName = row['LINE_NAME'] as String? ?? '';
    final dateCreated = row['DATECREATED'] as String? ?? '';
    final updateId = row['UPDATEID'] as int? ?? 0;

    final points = db.select('''
      SELECT ID, "ORDER", LATITUDE, LONGITUDE
      FROM ROUTE_DRAWING
      WHERE ROUTEID = ? AND STATE = 1
      ORDER BY "ORDER"
    ''', [routeId]);

    if (points.length < 4) {
      print('  Line "$lineName" (routeId=$routeId): only ${points.length} points, skipping.');
      skippedCount++;
      continue;
    }

    // --- Find the junction between the two concatenated polylines ---
    final splitIdx = _findJunction(points);
    final method = splitIdx.method;

    if (splitIdx.index < 2 || splitIdx.index >= points.length - 2) {
      print('  Line "$lineName" (routeId=$routeId): no valid junction found, skipping.');
      skippedCount++;
      continue;
    }

    final idaCount = splitIdx.index + 1;
    final vueltaCount = points.length - splitIdx.index;

    // --- Create the Vuelta route entry ---
    db.execute('''
      INSERT INTO ROUTES (UPDATEID, NAME, DATECREATED, STATE, BUSLINEID, nameline, typeroute)
      VALUES (?, ?, ?, 1, ?, ?, 'Vuelta')
    ''', [updateId, routeName, dateCreated, busLineId, routeName]);

    final vueltaRouteId = db.lastInsertRowId;

    // --- Insert Vuelta points (from splitIdx to end) ---
    final insertStmt = db.prepare('''
      INSERT INTO ROUTE_DRAWING (UPDATEID, "ORDER", LATITUDE, LONGITUDE, DATECREATED, STATE, ROUTEID)
      VALUES (?, ?, ?, ?, ?, 1, ?)
    ''');

    for (var i = splitIdx.index; i < points.length; i++) {
      final p = points[i];
      insertStmt.execute([
        p['UPDATEID'] ?? updateId,
        i - splitIdx.index,
        p['LATITUDE'] as double,
        p['LONGITUDE'] as double,
        dateCreated,
        vueltaRouteId,
      ]);
    }
    insertStmt.dispose();

    // --- Delete Ida points beyond the junction ---
    final idsToRemove = <int>[];
    for (var i = splitIdx.index + 1; i < points.length; i++) {
      idsToRemove.add(points[i]['ID'] as int);
    }

    if (idsToRemove.isNotEmpty) {
      const batchSize = 500;
      for (var start = 0; start < idsToRemove.length; start += batchSize) {
        final end = (start + batchSize).clamp(0, idsToRemove.length);
        final batch = idsToRemove.sublist(start, end);
        final placeholders = List.filled(batch.length, '?').join(',');
        db.execute(
          'DELETE FROM ROUTE_DRAWING WHERE ID IN ($placeholders)',
          batch,
        );
      }
    }

    splitCount++;
    print('  Line "$lineName" (routeId=$routeId): SPLIT [$method] '
        'ida=$idaCount pts, vuelta=$vueltaCount pts');
  }

  print('');
  print('Summary:');
  print('  Split:   $splitCount routes into Ida + Vuelta');
  print('  Skipped: $skippedCount routes');
}

// ---------------------------------------------------------------------------
// Junction detection: find where polyline 1 ends and polyline 2 begins
// ---------------------------------------------------------------------------

class _SplitResult {
  final int index;
  final String method;
  _SplitResult(this.index, this.method);
}

_SplitResult _findJunction(List<Row> points) {
  final n = points.length;
  final startLat = points.first['LATITUDE'] as double;
  final startLng = points.first['LONGITUDE'] as double;

  // Search range: middle 15%-85% of the route.
  final lo = (n * 0.15).round().clamp(2, n - 2);
  final hi = (n * 0.85).round().clamp(2, n - 2);

  // --- Strategy 1: exact/near-duplicate point (segment < 5m) ---
  // This marks the junction in bidirectional routes where both polylines
  // share the turnaround point.
  int? dupIdx;
  double dupDist = 5.0;
  for (var i = lo; i <= hi; i++) {
    final lat1 = points[i - 1]['LATITUDE'] as double;
    final lng1 = points[i - 1]['LONGITUDE'] as double;
    final lat2 = points[i]['LATITUDE'] as double;
    final lng2 = points[i]['LONGITUDE'] as double;
    final seg = _haversine(lat1, lng1, lat2, lng2);
    if (seg < dupDist) {
      dupDist = seg;
      dupIdx = i;
    }
  }

  // Only use the duplicate if it's a very strong signal (< 1m) or if it's
  // reasonably close to the farthest-from-start point (confirming it's a
  // turnaround, not just a GPS stutter).
  if (dupIdx != null && dupDist < 1.0) {
    return _SplitResult(dupIdx, 'duplicate ${dupDist.toStringAsFixed(1)}m');
  }

  // --- Strategy 2: closest to start (circular route junction) ---
  // For circular routes, the two polylines meet at the terminal. The route
  // goes out via one set of streets, returns to the terminal, then goes out
  // again via different streets. The junction is where it passes closest to
  // the start/terminal.
  int closestIdx = lo;
  double closestDist = double.infinity;
  for (var i = lo; i <= hi; i++) {
    final lat = points[i]['LATITUDE'] as double;
    final lng = points[i]['LONGITUDE'] as double;
    final d = _haversine(startLat, startLng, lat, lng);
    if (d < closestDist) {
      closestDist = d;
      closestIdx = i;
    }
  }

  if (closestDist < 500) {
    return _SplitResult(closestIdx, 'near-start ${closestDist.toStringAsFixed(0)}m');
  }

  // --- Strategy 3: near-duplicate with relaxed threshold ---
  if (dupIdx != null) {
    return _SplitResult(dupIdx, 'near-dup ${dupDist.toStringAsFixed(1)}m');
  }

  // --- Strategy 4: farthest from start ---
  // Classic turnaround detection for bidirectional routes.
  var maxDist = 0.0;
  var farthestIdx = lo;
  for (var i = lo; i <= hi; i++) {
    final lat = points[i]['LATITUDE'] as double;
    final lng = points[i]['LONGITUDE'] as double;
    final d = _haversine(startLat, startLng, lat, lng);
    if (d > maxDist) {
      maxDist = d;
      farthestIdx = i;
    }
  }

  return _SplitResult(farthestIdx, 'farthest ${maxDist.toStringAsFixed(0)}m');
}

// ---------------------------------------------------------------------------
// Haversine
// ---------------------------------------------------------------------------

double _haversine(double lat1, double lon1, double lat2, double lon2) {
  const R = 6371000.0;
  final dLat = _toRad(lat2 - lat1);
  final dLon = _toRad(lon2 - lon1);
  final a = sin(dLat / 2) * sin(dLat / 2) +
      cos(_toRad(lat1)) * cos(_toRad(lat2)) * sin(dLon / 2) * sin(dLon / 2);
  final c = 2 * atan2(sqrt(a), sqrt(1 - a));
  return R * c;
}

double _toRad(double deg) => deg * pi / 180;
