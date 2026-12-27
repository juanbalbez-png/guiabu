import 'dart:async';
import 'dart:isolate';

import '../domain/models/lat_lng_point.dart';
import '../domain/models/nearby_route.dart';
import 'route_finder.dart';
import 'route_index.dart';

/// Request kinds understood by the search isolate.
class _RequestKind {
  static const int load = 0;
  static const int journeys = 1;
  static const int nearby = 2;
}

/// How many city indexes the isolate keeps warm at once.
const int _maxCachedIndexes = 2;

class _Request {
  final int id;
  final int kind;
  final int? cityId;
  final RouteDrawingPayload? payload;
  final LatLngPoint? a;
  final LatLngPoint? b;
  final JourneySearchOptions? options;
  final double? radiusM;

  const _Request.load(this.id, this.cityId, this.payload)
      : kind = _RequestKind.load,
        a = null,
        b = null,
        options = null,
        radiusM = null;

  const _Request.journeys(
      this.id, this.a, this.b, this.options, this.cityId)
      : kind = _RequestKind.journeys,
        payload = null,
        radiusM = null;

  const _Request.nearby(this.id, this.a, this.cityId, {this.radiusM})
      : kind = _RequestKind.nearby,
        payload = null,
        b = null,
        options = null;
}

class _Reply {
  final int id;
  final Object? value;
  final String? error;

  const _Reply(this.id, this.value, this.error);
}

/// Runs journey and nearby searches on a long-lived background isolate.
///
/// The expensive part of a search is having route geometry to search. Here the
/// geometry is loaded once per city and stays warm, so a tap costs only the
/// query itself. SQLite access deliberately stays on the main isolate: only the
/// compact [RouteDrawingPayload] crosses the boundary, and the index derived
/// from it is built on the isolate that will use it.
class JourneySearchService {
  static const Duration _startupTimeout = Duration(seconds: 10);

  Isolate? _isolate;
  SendPort? _commands;
  ReceivePort? _replies;

  final Map<int, Completer<Object?>> _pending = {};
  int _nextId = 0;
  bool _dead = false;

  Future<void>? _boot;
  int? _cityId;

  /// Serialises city loads. Two overlapping `ensureCity` calls, as can happen
  /// when a query and a warm-up race, must not interleave or leave the service
  /// believing it holds a city it never finished loading.
  Future<void> _loadChain = Future<void>.value();

  /// Cities the isolate still holds, oldest first. Mirrors the isolate's own
  /// LRU so callers can skip the database read when switching back.
  final Set<int> _warm = <int>{};

  /// Milliseconds the isolate spent indexing the loaded city.
  Duration lastIndexBuildTime = Duration.zero;

  bool get isReady => _commands != null && !_dead;
  int? get cityId => _cityId;

  /// Whether the isolate already has an index for [cityId].
  ///
  /// Only answers for cities this service has loaded, and never claims one the
  /// isolate has since evicted.
  bool isWarm(int cityId) => _warm.contains(cityId);

  /// Starts the isolate if needed and guarantees [cityId] is indexed on it.
  ///
  /// Returns true if the index had to be built, false when a warm one was
  /// already available.
  Future<bool> ensureCity(RouteDrawingPayload payload, int cityId) {
    final load = _loadChain.then((_) => _loadCity(payload, cityId));
    // Keep the chain alive even if this load fails, so later calls still run.
    _loadChain = load.then((_) {}, onError: (_) {});
    return load;
  }

  Future<bool> _loadCity(RouteDrawingPayload payload, int cityId) async {
    if (_dead) {
      throw StateError('JourneySearchService has been disposed');
    }
    await _ensureBooted();
    if (_cityId == cityId) return false;

    final sw = Stopwatch()..start();
    final completer = _send(_Request.load(_nextId++, cityId, payload));
    // Recorded only once the isolate confirms, so a concurrent caller that
    // arrives mid-load queues behind this one rather than reading a false ready.
    try {
      final result = await completer.future.timeout(_startupTimeout);
      _cityId = cityId;
      _markWarm(cityId);
      final (built, buildMs) = result! as (bool, int);
      lastIndexBuildTime = built
          ? sw.elapsed
          : Duration(milliseconds: buildMs);
      return built;
    } catch (_) {
      if (_cityId == cityId) _cityId = null;
      rethrow;
    }
  }

  void _markWarm(int cityId) {
    _warm.remove(cityId);
    _warm.add(cityId);
    while (_warm.length > _maxCachedIndexes) {
      _warm.remove(_warm.first);
    }
  }

  Future<JourneySearchResult> findJourneys(
    LatLngPoint origin,
    LatLngPoint destination, {
    JourneySearchOptions options = const JourneySearchOptions(),
  }) async {
    if (!isReady) {
      throw StateError('JourneySearchService is not ready');
    }
    final value = await _send(
      _Request.journeys(_nextId++, origin, destination, options, _cityId),
    ).future;
    return value! as JourneySearchResult;
  }

  Future<List<NearbyRoute>> findNearbyRoutes(
    LatLngPoint point, {
    double radiusM = 2000,
  }) async {
    if (!isReady) {
      throw StateError('JourneySearchService is not ready');
    }
    final value = await _send(
      _Request.nearby(_nextId++, point, _cityId, radiusM: radiusM),
    ).future;
    return (value! as List).cast<NearbyRoute>();
  }

  Future<void> dispose() async {
    if (_dead) return;
    _dead = true;
    _failPending(StateError('JourneySearchService disposed'));
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _commands = null;
    _replies?.close();
    _replies = null;
    _boot = null;
    _cityId = null;
  }

  Completer<Object?> _send(_Request request) {
    final completer = Completer<Object?>();
    _pending[request.id] = completer;
    _commands!.send(request);
    return completer;
  }

  Future<void> _ensureBooted() {
    return _boot ??= _bootIsolate();
  }

  Future<void> _bootIsolate() async {
    final replies = ReceivePort();
    _replies = replies;
    // The isolate answers on the same port, so exit notifications and uncaught
    // errors arrive here too and are told apart by message shape.
    replies.listen(_onMessage);

    try {
      final ready = ReceivePort();
      // Two distinct ports: `reply` carries answers for the lifetime of the
      // isolate, while `ready` is only the handshake that hands over the
      // command port and is closed immediately afterwards.
      final ports = (reply: replies.sendPort, ready: ready.sendPort);
      _isolate = await Isolate.spawn(
        _searchIsolateEntry,
        ports,
        onExit: replies.sendPort,
        onError: replies.sendPort,
        errorsAreFatal: true,
      ).timeout(_startupTimeout);
      _commands = await ready.first as SendPort;
      ready.close();
    } catch (_) {
      _dead = true;
      _replies?.close();
      _replies = null;
      _boot = null;
      rethrow;
    }
  }

  void _onMessage(Object? message) {
    if (message is _Reply) {
      final completer = _pending.remove(message.id);
      if (completer == null || completer.isCompleted) return;
      if (message.error != null) {
        completer.completeError(StateError(message.error!));
      } else {
        completer.complete(message.value);
      }
      return;
    }

    // A bare null is the exit notification; a List is an uncaught isolate error.
    final reason = message is List
        ? 'Search isolate crashed: ${message.join(' | ')}'
        : 'Search isolate stopped unexpectedly';
    _dead = true;
    _commands = null;
    _failPending(StateError(reason));
    _replies?.close();
    _replies = null;
  }

  void _failPending(Object error) {
    if (_pending.isEmpty) return;
    final pending = List.of(_pending.values);
    _pending.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) completer.completeError(error);
    }
  }
}

/// Isolate entry point: keeps one index per city alive for the isolate's
/// lifetime and answers queries against it.
void _searchIsolateEntry(({SendPort reply, SendPort ready}) ports) {
  final replyTo = ports.reply;
  final commands = ReceivePort();
  final indexes = <int, RouteIndex>{};
  ports.ready.send(commands.sendPort);

  commands.listen((Object? message) {
    if (message is! _Request) return;
    try {
      switch (message.kind) {
        case _RequestKind.load:
          final cityId = message.cityId!;
          if (indexes.containsKey(cityId)) {
            print('[routes] isolate: city $cityId already warm '
                '(${indexes[cityId]!.routeCount} routes)');
            _evict(indexes, cityId);
            replyTo.send(_Reply(message.id, (false, 0), null));
            break;
          }
          print('[routes] isolate: building index for city $cityId '
              '(payload: ${message.payload!.routeCount} routes, '
              '${message.payload!.lats.length} points)');
          final sw = Stopwatch()..start();
          indexes[cityId] = RouteIndex(message.payload!);
          sw.stop();
          print('[routes] isolate: index built in ${sw.elapsedMilliseconds}ms '
              '(${indexes[cityId]!.routeCount} routes, '
              '${indexes[cityId]!.totalPoints} densified points)');
          _evict(indexes, cityId);
          replyTo.send(_Reply(message.id, (true, sw.elapsedMilliseconds), null));
        case _RequestKind.journeys:
        case _RequestKind.nearby:
          final index = indexes[message.cityId!];
          if (index == null) {
            print('[routes] isolate: ERROR — city ${message.cityId} not indexed! '
                'Available: ${indexes.keys.toList()}');
            throw StateError('City ${message.cityId} is not indexed');
          }
          print('[routes] isolate: ${message.kind == _RequestKind.journeys ? "journey" : "nearby"} '
              'search on city ${message.cityId} '
              '(${index.routeCount} routes)');
          final search = JourneySearch(
            index,
            message.options ?? const JourneySearchOptions(),
          );
          final value = message.kind == _RequestKind.journeys
              ? search.findJourneys(message.a!, message.b!) as Object
              : search.findNearbyRoutes(message.a!, radiusM: message.radiusM ?? 2000) as Object;
          replyTo.send(_Reply(message.id, value, null));
        default:
          throw StateError('Unknown request kind ${message.kind}');
      }
    } catch (error) {
      print('[routes] isolate: ERROR — $error');
      replyTo.send(_Reply(message.id, null, error.toString()));
    }
  });
}

/// Keeps memory bounded by dropping the least recently used index, so hopping
/// between two cities stays instant without holding every city forever.
void _evict(Map<int, RouteIndex> indexes, int keepCityId) {
  while (indexes.length > _maxCachedIndexes) {
    final victim = indexes.keys.firstWhere((id) => id != keepCityId);
    indexes.remove(victim);
  }
}
