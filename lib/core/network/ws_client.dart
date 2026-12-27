import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:math' as math;

import 'package:web_socket_channel/web_socket_channel.dart';

import '../config/ws_config.dart';
import 'ws_route.dart';

export 'ws_route.dart';

/// Close codes sent by the route-ws-gateway.
abstract final class WsCloseCodes {
  static const normal = 1000;

  /// The node is restarting (deploy / scale-down): reconnect to another node.
  static const serviceRestart = 1012;

  /// The token is missing, expired or lacks the required scope.
  static const unauthorized = 4001;

  /// No routes were sent in time after connecting.
  static const noRoutes = 4002;
}

/// Supplies the token for the handshake. Return `null` when the gateway runs
/// without authentication. [forceRefresh] is `true` after a 4001 close.
typedef WsTokenProvider = Future<String?> Function({bool forceRefresh});

/// Opens a channel; replaceable in tests.
typedef WsChannelFactory = WebSocketChannel Function(Uri uri);

/// WebSocket client for the route-ws-gateway.
///
/// - Connects only while there are routes to follow and the app is in the
///   foreground: an idle app holds no connection on the server.
/// - A route is the pair (idCliente, numeroRuta), see [WsRoute].
/// - Changing routes never reconnects: it sends
///   `{"type":"set","routes":[{"idCliente":"5","numeroRuta":"9"}]}`
///   on the open socket, and the gateway answers with the last position of
///   every vehicle on the newly added routes. With no routes the socket stays
///   open for [idleGrace] in case the user picks another one.
/// - Reconnects with exponential backoff plus jitter, so that a node restart
///   does not make every client reconnect in the same second.
/// - On 4001 asks [tokenProvider] for a fresh token before reconnecting.
///
/// [messages] is a broadcast stream that survives reconnections.
class WsClient {
  WsClient({
    required this.url,
    this.tokenProvider,
    WsChannelFactory? channelFactory,
    math.Random? random,
    this.minBackoff = WsConfig.reconnectMinDelay,
    this.maxBackoff = WsConfig.reconnectMaxDelay,
    this.connectTimeout = WsConfig.connectTimeout,
    this.idleGrace = WsConfig.idleGrace,
  })  : _channelFactory = channelFactory ?? WebSocketChannel.connect,
        _random = random ?? math.Random();

  final String url;
  final WsTokenProvider? tokenProvider;
  final Duration minBackoff;
  final Duration maxBackoff;
  final Duration connectTimeout;

  /// How long the socket stays open with no routes (user closed one route and
  /// is about to pick another): switching routes never reconnects.
  final Duration idleGrace;

  final WsChannelFactory _channelFactory;
  final math.Random _random;

  /// A connection that lasted this long counts as healthy: the backoff restarts.
  static const _stableAfter = Duration(seconds: 10);

  /// After a 1012 restart, spread reconnections over a wider window
  /// (attempt 3 ≈ 4–8 s with the default backoff).
  static const _restartAttempt = 3;

  final _messages = StreamController<String>.broadcast();
  final _connection = StreamController<bool>.broadcast();

  Set<WsRoute> _routes = const {};
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _retryTimer;
  Timer? _idleTimer;
  DateTime? _openedAt;
  int _attempt = 0;
  bool _connecting = false;
  bool _paused = false;
  bool _disposed = false;
  bool _refreshToken = false;

  /// Text frames received from the server.
  Stream<String> get messages => _messages.stream;

  /// `true` when the socket opens, `false` when it closes.
  Stream<bool> get connectionChanges => _connection.stream;

  bool get isConnected => _channel != null;

  Set<WsRoute> get routes => _routes;

  /// Routes to follow. Connects, updates or disconnects as needed.
  void setRoutes(Iterable<WsRoute> routes) {
    final next = routes.toSet();
    if (next.length == _routes.length && next.containsAll(_routes)) return;
    _routes = Set.unmodifiable(next);
    _sync();
  }

  /// App went to the background: release the connection.
  void pause() {
    if (_paused) return;
    _paused = true;
    _sync();
  }

  /// App came back to the foreground: reconnect right away.
  void resume() {
    if (!_paused) return;
    _paused = false;
    _attempt = 0;
    _retryTimer?.cancel();
    _retryTimer = null;
    _sync();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _retryTimer?.cancel();
    _idleTimer?.cancel();
    await _closeChannel();
    await _messages.close();
    await _connection.close();
  }

  /// Delay before reconnection number [attempt] (0-based): "equal jitter",
  /// a random value between half and all of `min · 2^attempt`, capped at [max].
  static Duration backoffDelay(
    int attempt, {
    required Duration min,
    required Duration max,
    required math.Random random,
  }) {
    final exp = math.min(attempt, 20);
    final capMs = math.min(max.inMilliseconds, min.inMilliseconds * (1 << exp));
    final half = capMs ~/ 2;
    return Duration(milliseconds: half + random.nextInt(half + 1));
  }

  // ─── Internals ────────────────────────────────────────────────────────

  bool get _wantsConnection => !_disposed && !_paused && _routes.isNotEmpty;

  void _sync() {
    if (_disposed || _paused) {
      _cancelTimers();
      unawaited(_closeChannel());
      return;
    }
    if (_routes.isEmpty) {
      _retryTimer?.cancel();
      _retryTimer = null;
      if (_channel != null) {
        // Keep the socket for a while: the user is probably switching routes.
        _sendRoutes();
        _idleTimer ??= Timer(idleGrace, () {
          _idleTimer = null;
          if (_routes.isEmpty) unawaited(_closeChannel());
        });
      }
      return;
    }
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_channel != null) {
      _sendRoutes();
    } else if (!_connecting && !(_retryTimer?.isActive ?? false)) {
      unawaited(_connect());
    }
  }

  Future<void> _connect() async {
    if (!_wantsConnection || _connecting || _channel != null) return;
    _connecting = true;
    _retryTimer = null;
    try {
      final token = await tokenProvider?.call(forceRefresh: _refreshToken);
      _refreshToken = false;

      var uri = Uri.parse(url);
      if (token != null && token.isNotEmpty) {
        // Query param works on every platform, web included (no WS headers there).
        uri = uri.replace(queryParameters: {...uri.queryParameters, 'token': token});
      }

      final channel = _channelFactory(uri);
      await channel.ready.timeout(connectTimeout);
      if (!_wantsConnection) {
        await channel.sink.close(WsCloseCodes.normal);
        return;
      }

      _channel = channel;
      _openedAt = DateTime.now();
      _subscription = channel.stream.listen(
        (data) {
          if (data is String && !_messages.isClosed) _messages.add(data);
        },
        onError: (Object e) {
          dev.log('stream error: $e', name: 'WS');
          _onClosed(channel);
        },
        onDone: () => _onClosed(channel),
        cancelOnError: true,
      );
      if (!_connection.isClosed) _connection.add(true);
      dev.log('connected, routes=${_routes.length}', name: 'WS');
      _sendRoutes();
    } catch (e) {
      dev.log('connect failed: $e', name: 'WS');
      _scheduleRetry();
    } finally {
      _connecting = false;
    }
  }

  void _onClosed(WebSocketChannel channel) {
    if (!identical(channel, _channel)) return; // already handled / closed by us
    final code = channel.closeCode;
    _channel = null;
    _subscription = null;
    if (!_connection.isClosed) _connection.add(false);
    dev.log('closed code=$code', name: 'WS');

    final openedAt = _openedAt;
    if (openedAt != null && DateTime.now().difference(openedAt) >= _stableAfter) {
      _attempt = 0;
    }
    switch (code) {
      case WsCloseCodes.unauthorized:
        _refreshToken = true;
      case WsCloseCodes.serviceRestart:
        _attempt = math.max(_attempt, _restartAttempt);
    }
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (!_wantsConnection) return;
    _retryTimer?.cancel();
    final delay = backoffDelay(
      _attempt++,
      min: minBackoff,
      max: maxBackoff,
      random: _random,
    );
    dev.log('reconnecting in ${delay.inMilliseconds} ms', name: 'WS');
    _retryTimer = Timer(delay, () => unawaited(_connect()));
  }

  void _sendRoutes() {
    final channel = _channel;
    if (channel == null) return;
    final routes = _routes.toList()..sort((a, b) => a.key.compareTo(b.key));
    channel.sink.add(jsonEncode({
      'type': 'set',
      'routes': [for (final r in routes) r.toJson()],
    }));
  }

  void _cancelTimers() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _idleTimer?.cancel();
    _idleTimer = null;
  }

  Future<void> _closeChannel() async {
    final channel = _channel;
    final subscription = _subscription;
    _channel = null;
    _subscription = null;
    if (channel == null) return;
    if (!_connection.isClosed) _connection.add(false);
    await subscription?.cancel();
    try {
      await channel.sink.close(WsCloseCodes.normal);
    } catch (_) {
      // Already closed.
    }
  }
}
