import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../domain/models/models.dart';
import '../../routing/route_index.dart';
import 'route_payload_cache.dart';

class SqliteDatasource {
  /// The open handle, memoized as a future rather than a value.
  ///
  /// Several providers can ask for the database at once on startup. If each
  /// one ran [_initDatabase], two of them could copy the bundled database over
  /// each other and leave a half-written file behind, which SQLite then reports
  /// as "file is not a database".
  Future<Database>? _dbFuture;

  Future<Database> get database => _dbFuture ??= _initDatabase();

  /// In-memory cache: cityId → bus lines list.
  final Map<int, List<BusLine>> _busLinesCache = {};

  /// Lazily built, because it needs the databases path.
  Future<RoutePayloadCache>? _cache;

  Future<RoutePayloadCache> get _payloadCache => _cache ??= _buildCache();

  Future<RoutePayloadCache> _buildCache() async => RoutePayloadCache(
        Directory(await getDatabasesPath()),
        _dbVersion,
      );

  // Bumped to 8 for Santa Cruz Ida/Vuelta route split.
  static const _dbVersion = 8; // bump when gatabus.db asset is updated

  Future<Database> _initDatabase() async {
    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, 'gatabus.db');
    final versionFile = File(p.join(dbDir, 'gatabus.db.version'));

    final currentVersion =
        versionFile.existsSync() ? int.tryParse(versionFile.readAsStringSync()) ?? 0 : 0;

    if (!await File(dbPath).exists() || currentVersion < _dbVersion) {
      final sw = Stopwatch()..start();
      final data = await rootBundle.load('assets/data/gatabus.db');
      final encrypted = data.buffer.asUint8List();
      final bytes = _xorDecrypt(encrypted);

      // Fail loudly here rather than writing a non-database and leaving every
      // later launch with SQLITE_NOTADB. This happens when the bundled asset
      // was not encrypted: run `dart run tool/encrypt_db.dart`.
      if (!_looksLikeSqlite(bytes)) {
        throw StateError(
          'assets/data/gatabus.db does not decrypt to a SQLite database. '
          'The bundled asset must be encrypted: run `dart run '
          'tool/encrypt_db.dart` before building.',
        );
      }

      // Write beside the target and rename, so an interrupted copy cannot leave
      // a truncated gatabus.db behind.
      final temp = File('$dbPath.tmp');
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(dbPath);
      await versionFile.writeAsString('$_dbVersion');
      _log('copied gatabus.db (${(bytes.length / 1e6).toStringAsFixed(1)} MB) '
          'in ${sw.elapsedMilliseconds} ms');
    }

    return openDatabase(dbPath, readOnly: true);
  }

  static const _sqliteMagic = <int>[
    0x53, 0x51, 0x4C, 0x69, 0x74, 0x65, 0x20, 0x66, // "SQLite f"
    0x6F, 0x72, 0x6D, 0x61, 0x74, 0x20, 0x33, 0x00, // "ormat 3\0"
  ];

  static bool _looksLikeSqlite(Uint8List bytes) {
    if (bytes.length < _sqliteMagic.length) return false;
    for (var i = 0; i < _sqliteMagic.length; i++) {
      if (bytes[i] != _sqliteMagic[i]) return false;
    }
    return true;
  }

  Future<List<City>> getCities() async {
    final db = await database;
    final rows = await db.query('CITIES', where: 'STATE = 1');
    return rows.map((row) => City(
      id: row['ID'] as int,
      name: row['NAME'] as String,
      centerLat: row['latitude'] as double,
      centerLng: row['longitude'] as double,
    )).toList();
  }

  Future<List<BusLine>> getBusLines(int cityId) async {
    // Return cached data if available
    if (_busLinesCache.containsKey(cityId)) {
      return _busLinesCache[cityId]!;
    }

    final db = await database;

    // IDCLIENTE (tracking owner of the line) may be missing in older databases.
    final clientColumn =
        await _hasColumn(db, 'BUS_LINE', 'IDCLIENTE') ? 'bl.IDCLIENTE' : 'NULL';

    // Single query with JOIN + subquery instead of N+1 individual queries
    final rows = await db.rawQuery('''
      SELECT bl.ID AS BL_ID, bl.NAME AS BL_NAME, bl.TYPE AS BL_TYPE,
             $clientColumn AS BL_CLIENT,
             r.ID AS R_ID, r.NAME AS R_NAME, r.typeroute AS R_TYPE,
             (SELECT COUNT(*) FROM ROUTE_DRAWING WHERE ROUTEID = r.ID) AS POINT_COUNT
      FROM BUS_LINE bl
      LEFT JOIN ROUTES r ON r.BUSLINEID = bl.ID
      WHERE bl.CITYID = ? AND bl.STATE = 1
      ORDER BY bl.NAME, r.ID
    ''', [cityId]);

    // Group rows into BusLine objects preserving order
    final Map<int, List<BusLineRoute>> routesByLine = {};
    final Map<int, Map<String, dynamic>> lineMeta = {};
    final List<int> lineOrder = [];

    for (final row in rows) {
      final lineId = row['BL_ID'] as int;

      if (!lineMeta.containsKey(lineId)) {
        lineMeta[lineId] = row;
        routesByLine[lineId] = [];
        lineOrder.add(lineId);
      }

      if (row['R_ID'] != null) {
        final pointCount = row['POINT_COUNT'] as int;
        routesByLine[lineId]!.add(BusLineRoute(
          id: row['R_ID'] as int,
          busLineId: lineId,
          name: (row['R_NAME'] as String?) ?? '',
          typeRoute: (row['R_TYPE'] as String?) ?? 'Ida',
          points: pointCount > 0
              ? [RoutePoint(latitude: 0, longitude: 0, order: 0)]
              : [],
        ));
      }
    }

    final lines = lineOrder.map((lineId) {
      final meta = lineMeta[lineId]!;
      final client = meta['BL_CLIENT']?.toString().trim();
      return BusLine(
        id: lineId,
        name: (meta['BL_NAME'] as String?) ?? '',
        type: (meta['BL_TYPE'] as String?) ?? '',
        cityId: cityId,
        routes: routesByLine[lineId]!,
        clientId: (client == null || client.isEmpty) ? null : client,
      );
    }).toList();

    _busLinesCache[cityId] = lines;
    return lines;
  }

  /// Column names per table, read once.
  final Map<String, Set<String>> _columns = {};

  Future<bool> _hasColumn(Database db, String table, String column) async {
    final columns = _columns[table] ??= {
      for (final row in await db.rawQuery('PRAGMA table_info($table)'))
        (row['name'] as String).toUpperCase(),
    };
    return columns.contains(column.toUpperCase());
  }

  Future<List<RoutePoint>> getRouteDrawing(int routeId) async {
    final db = await database;
    final rows = await db.query(
      'ROUTE_DRAWING',
      where: 'ROUTEID = ?',
      whereArgs: [routeId],
      orderBy: '"ORDER"',
    );
    return rows.map((row) => RoutePoint(
      latitude: row['LATITUDE'] as double,
      longitude: row['LONGITUDE'] as double,
      order: (row['ORDER'] as int?) ?? 0,
    )).toList();
  }

  /// Loads every route drawing for a city as a compact, isolate-sendable
  /// payload.
  ///
  /// One batched query and flat typed lists, so a city of ~40k points crosses an
  /// isolate boundary as a buffer rather than tens of thousands of row objects.
  /// Routes with fewer than two points are dropped: they have no length and
  /// cannot participate in a projection.
  ///
  /// The result is cached on disk, because this query is by far the slowest part
  /// of opening a city and the data cannot change while the app is installed.
  /// The first load of a city pays for it; every later one does not.
  ///
  /// Concurrent callers for the same city share one load. Warming a city on
  /// selection and searching it can otherwise overlap, and running the query
  /// and the index build twice costs the user twice the wait.
  Future<RouteDrawingPayload> getRouteDrawingPayload(int cityId) {
    final inFlight = _loadingPayloads[cityId];
    if (inFlight != null) return inFlight;

    final load = _loadRouteDrawingPayload(cityId);
    _loadingPayloads[cityId] = load;
    return load.whenComplete(() => _loadingPayloads.remove(cityId));
  }

  /// City id → load currently running, so overlapping callers can share it.
  final Map<int, Future<RouteDrawingPayload>> _loadingPayloads = {};

  Future<RouteDrawingPayload> _loadRouteDrawingPayload(int cityId) async {
    final cache = await _payloadCache;
    final sw = Stopwatch()..start();

    final cached = await cache.read(cityId);
    if (cached != null) {
      lastPayloadLoadWasCached = true;
      _readMs = sw.elapsedMicroseconds / 1000;
      _log('city $cityId payload ${_readMs.round()} ms (disk cache)');
      return cached;
    }

    lastPayloadLoadWasCached = false;
    final payload = await _readRouteDrawingPayload(cityId);
    _readMs = sw.elapsedMicroseconds / 1000;
    _log('city $cityId payload ${_readMs.round()} ms (sqlite)');
    // Fire and forget: a search should never wait on the cache write.
    unawaited(cache.write(cityId, payload));
    return payload;
  }

  /// How long the most recent payload load took, for diagnosing slow cities.
  double _readMs = 0;

  static const _xorKey = <int>[0x4A, 0x67, 0x42, 0x75, 0x39, 0x6D, 0x58, 0x71];

  static Uint8List _xorDecrypt(Uint8List input) {
    final out = Uint8List(input.length);
    for (var i = 0; i < input.length; i++) {
      out[i] = input[i] ^ _xorKey[i % _xorKey.length];
    }
    return out;
  }

  static void _log(String message) {
    if (kDebugMode) debugPrint('[routes] $message');
  }

  /// Whether the most recent payload load was served from the disk cache.
  bool lastPayloadLoadWasCached = false;

  Future<RouteDrawingPayload> _readRouteDrawingPayload(int cityId) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT rd.ROUTEID, rd.LATITUDE, rd.LONGITUDE,
             r.BUSLINEID, r.typeroute, bl.NAME, bl.TYPE
      FROM ROUTE_DRAWING rd
      JOIN ROUTES r ON rd.ROUTEID = r.ID
      JOIN BUS_LINE bl ON r.BUSLINEID = bl.ID
      WHERE bl.CITYID = ? AND bl.STATE = 1
      ORDER BY rd.ROUTEID, rd."ORDER"
    ''', [cityId]);

    final routeIds = <int>[];
    final busLineIds = <int>[];
    final names = <String>[];
    final types = <String>[];
    final routeTypes = <String>[];
    final offsets = <int>[0];
    final lats = <double>[];
    final lngs = <double>[];

    var currentRoute = -1;
    var routeStart = 0;
    var pendingBusLineId = 0;
    var pendingName = '';
    var pendingType = '';
    var pendingRouteType = 'Ida';

    void closeRoute() {
      if (currentRoute < 0) return;
      if (lats.length - routeStart < 2) {
        // Too short to be routable: drop its points and metadata.
        lats.removeRange(routeStart, lats.length);
        lngs.removeRange(routeStart, lngs.length);
        return;
      }
      routeIds.add(currentRoute);
      busLineIds.add(pendingBusLineId);
      names.add(pendingName);
      types.add(pendingType);
      routeTypes.add(pendingRouteType);
      offsets.add(lats.length);
    }

    for (final row in rows) {
      final routeId = row['ROUTEID'] as int;
      if (routeId != currentRoute) {
        closeRoute();
        currentRoute = routeId;
        routeStart = lats.length;
        pendingBusLineId = row['BUSLINEID'] as int;
        pendingName = (row['NAME'] as String?) ?? '';
        pendingType = (row['TYPE'] as String?) ?? '';
        pendingRouteType = (row['typeroute'] as String?) ?? 'Ida';
      }
      lats.add(row['LATITUDE'] as double);
      lngs.add(row['LONGITUDE'] as double);
    }
    closeRoute();

    return RouteDrawingPayload(
      routeIds: Int32List.fromList(routeIds),
      busLineIds: Int32List.fromList(busLineIds),
      busLineNames: names,
      busLineTypes: types,
      routeTypes: routeTypes,
      offsets: Int32List.fromList(offsets),
      lats: Float64List.fromList(lats),
      lngs: Float64List.fromList(lngs),
    );
  }
}
