/// A route on the tracking gateway: the pair (idCliente, numeroRuta).
///
/// The same route number exists for different clients, so both parts are
/// needed. [key] (`"<idCliente>:<numeroRuta>"`) is the identity used across
/// the app; it matches the gateway's internal key.
class WsRoute {
  const WsRoute({required this.idCliente, required this.numeroRuta});

  final String idCliente;
  final String numeroRuta;

  String get key => '$idCliente:$numeroRuta';

  Map<String, String> toJson() => {'idCliente': idCliente, 'numeroRuta': numeroRuta};

  /// Key for a payload's `idCliente` / `numeroRuta` values, or `null` when
  /// either is missing.
  static String? keyOf(Object? idCliente, Object? numeroRuta) {
    final client = idCliente?.toString().trim() ?? '';
    final route = numeroRuta?.toString().trim() ?? '';
    if (client.isEmpty || route.isEmpty) return null;
    return '$client:$route';
  }

  @override
  bool operator ==(Object other) => other is WsRoute && other.key == key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => 'WsRoute($key)';
}
