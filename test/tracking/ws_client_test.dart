import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:guiabu/core/network/ws_client.dart';

/// Minimal stand-in for route-ws-gateway on a real local socket.
class FakeGateway {
  late HttpServer _server;
  final sockets = <WebSocket>[];
  final frames = <Map<String, dynamic>>[];
  final queries = <Map<String, String>>[];

  String get url => 'ws://127.0.0.1:${_server.port}/websocket';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((req) async {
      queries.add(req.uri.queryParameters);
      final ws = await WebSocketTransformer.upgrade(req);
      sockets.add(ws);
      ws.listen((m) => frames.add(jsonDecode(m as String) as Map<String, dynamic>));
    });
  }

  int get openSockets => sockets.where((s) => s.closeCode == null).length;

  Future<void> stop() async {
    for (final s in sockets) {
      await s.close();
    }
    await _server.close(force: true);
  }
}

Future<void> waitFor(bool Function() condition, {String? reason}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for ${reason ?? 'condition'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Route `n` of client 1, and its JSON as the gateway receives it.
WsRoute r(String n) => WsRoute(idCliente: '1', numeroRuta: n);
Map<String, String> j(String n) => {'idCliente': '1', 'numeroRuta': n};

void main() {
  late FakeGateway gateway;
  late WsClient client;

  WsClient newClient({
    WsTokenProvider? tokenProvider,
    Duration idleGrace = const Duration(milliseconds: 300),
  }) =>
      WsClient(
        url: gateway.url,
        tokenProvider: tokenProvider,
        minBackoff: const Duration(milliseconds: 10),
        maxBackoff: const Duration(milliseconds: 200),
        idleGrace: idleGrace,
      );

  setUp(() async {
    gateway = FakeGateway();
    await gateway.start();
  });

  tearDown(() async {
    await client.dispose();
    await gateway.stop();
  });

  test('does not connect until there are routes, then sends them sorted', () async {
    client = newClient();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(gateway.sockets, isEmpty);

    client.setRoutes({r('45'), r('12')});
    await waitFor(() => gateway.frames.isNotEmpty, reason: 'set frame');

    expect(gateway.sockets, hasLength(1));
    expect(gateway.frames.single, {
      'type': 'set',
      'routes': [j('12'), j('45')],
    });
    expect(gateway.queries.single.containsKey('token'), isFalse);
  });

  test('switching routes reuses the same connection', () async {
    client = newClient(idleGrace: const Duration(seconds: 5));
    client.setRoutes({r('1')});
    await waitFor(() => gateway.frames.length == 1);

    client.setRoutes({r('1'), r('2')});
    await waitFor(() => gateway.frames.length == 2);
    expect(gateway.frames.last['routes'], [j('1'), j('2')]);

    client.setRoutes({r('2'), r('1')}); // same set: nothing sent
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(gateway.frames, hasLength(2));

    // Closes one route and opens another: still the same socket.
    client.setRoutes(const {});
    await waitFor(() => gateway.frames.length == 3);
    expect(gateway.frames.last['routes'], isEmpty);
    client.setRoutes({r('9')});
    await waitFor(() => gateway.frames.length == 4);
    expect(gateway.frames.last['routes'], [j('9')]);

    expect(gateway.sockets, hasLength(1), reason: 'no reconnection');
    expect(gateway.openSockets, 1);
  });

  test('closes after the idle grace when no route is left', () async {
    client = newClient(idleGrace: const Duration(milliseconds: 200));
    client.setRoutes({r('1')});
    await waitFor(() => gateway.openSockets == 1);

    client.setRoutes(const {});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(gateway.openSockets, 1, reason: 'kept open during the grace');

    await waitFor(() => gateway.openSockets == 0, reason: 'closed after grace');
    expect(client.isConnected, isFalse);

    client.setRoutes({r('2')}); // reconnects on demand
    await waitFor(() => gateway.openSockets == 1);
    expect(gateway.sockets, hasLength(2));
  });

  test('forwards server messages', () async {
    client = newClient();
    final received = <String>[];
    final sub = client.messages.listen(received.add);
    client.setRoutes({r('7')});
    await waitFor(() => gateway.sockets.isNotEmpty);

    gateway.sockets.single.add('{"idCliente":1,"numeroRuta":"7","imei":"A"}');
    await waitFor(() => received.isNotEmpty);
    expect(received.single, '{"idCliente":1,"numeroRuta":"7","imei":"A"}');
    await sub.cancel();
  });

  // dart:io refuses to *send* 1012 (it is fine receiving it, which is what the
  // app does), so the fake gateway closes with 1001 "going away".
  test('reconnects after the server closes and re-sends its routes', () async {
    client = newClient();
    client.setRoutes({r('9')});
    await waitFor(() => gateway.frames.length == 1);

    await gateway.sockets.first.close(1001, 'going away');

    await waitFor(() => gateway.sockets.length == 2, reason: 'reconnection');
    await waitFor(() => gateway.frames.length == 2, reason: 'routes re-sent');
    expect(gateway.frames.last['routes'], [j('9')]);
  });

  test('asks for a fresh token after 4001', () async {
    final calls = <bool>[];
    client = newClient(tokenProvider: ({bool forceRefresh = false}) async {
      calls.add(forceRefresh);
      return forceRefresh ? 'fresh' : 'stale';
    });
    client.setRoutes({r('3')});
    await waitFor(() => gateway.sockets.length == 1);
    expect(gateway.queries.first['token'], 'stale');

    await gateway.sockets.first.close(WsCloseCodes.unauthorized, 'unauthorized');

    await waitFor(() => gateway.sockets.length == 2, reason: 'reconnection');
    expect(calls, [false, true]);
    expect(gateway.queries.last['token'], 'fresh');
  });

  test('pause releases the connection and resume restores it', () async {
    client = newClient();
    client.setRoutes({r('5')});
    await waitFor(() => gateway.openSockets == 1);

    client.pause();
    await waitFor(() => gateway.openSockets == 0, reason: 'closed on pause');

    client.setRoutes({r('5'), r('6')}); // changes while paused do not connect
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(gateway.sockets, hasLength(1));

    client.resume();
    await waitFor(() => gateway.openSockets == 1, reason: 'reopened');
    await waitFor(() => gateway.frames.length == 2);
    expect(gateway.frames.last['routes'], [j('5'), j('6')]);
  });

  test('keeps retrying while the gateway is down', () async {
    await gateway.stop();
    client = WsClient(
      url: 'ws://127.0.0.1:1/websocket',
      minBackoff: const Duration(milliseconds: 10),
      maxBackoff: const Duration(milliseconds: 50),
    );
    client.setRoutes({r('1')});
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(client.isConnected, isFalse);
    // Restart so tearDown has something to stop.
    gateway = FakeGateway();
    await gateway.start();
  });

  group('backoffDelay', () {
    const min = Duration(seconds: 1);
    const max = Duration(seconds: 30);

    test('grows exponentially within [cap/2, cap] and is capped', () {
      final random = math.Random(42);
      for (var attempt = 0; attempt < 30; attempt++) {
        final cap = math.min(30000, 1000 * (1 << math.min(attempt, 20)));
        for (var i = 0; i < 50; i++) {
          final d = WsClient.backoffDelay(attempt, min: min, max: max, random: random)
              .inMilliseconds;
          expect(d, inInclusiveRange(cap ~/ 2, cap));
        }
      }
    });

    test('spreads clients out (jitter)', () {
      final random = math.Random(7);
      final delays = {
        for (var i = 0; i < 200; i++)
          WsClient.backoffDelay(3, min: min, max: max, random: random).inMilliseconds,
      };
      expect(delays.length, greaterThan(150));
    });
  });
}
