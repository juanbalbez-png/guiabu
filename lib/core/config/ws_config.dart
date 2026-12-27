/// WebSocket configuration constants.
///
/// There is no login: GuiaBu is a public app, so nothing secret can live in it.
/// If the gateway enables auth, the token must come from an anonymous token
/// endpoint (see `WsClient.tokenProvider`), never from credentials in the app.
class WsConfig {
  WsConfig._();

  // WebSocket — route-ws-gateway.
  // Override per build: flutter run --dart-define=GUIABU_WS_URL=wss://host/websocket
  // Default: the gateway on the dev machine as seen from the Android emulator.
  static const wsUrl = String.fromEnvironment(
    'GUIABU_WS_URL',
    defaultValue: 'ws://10.0.2.2:9018/websocket',
  );

  // Timeouts & reconnect (exponential backoff with jitter)
  static const connectTimeout = Duration(seconds: 10);
  static const reconnectMinDelay = Duration(seconds: 1);
  static const reconnectMaxDelay = Duration(seconds: 30);

  // Socket kept open with no routes (user switching routes) before closing.
  static const idleGrace = Duration(seconds: 60);
}
