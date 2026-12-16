import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../routing/route_index.dart';

/// On-disk cache of a city's route geometry, in a flat binary layout.
///
/// Reading route drawings out of SQLite is the slowest part of opening a city:
/// the query hands back one boxed `Map` per point, tens of thousands of them,
/// and the database has no usable index for it. The data ships with the app and
/// never changes, so the parsed form only has to be produced once. Caching it
/// turns a multi-hundred-millisecond query into one sequential read of a few
/// hundred kilobytes.
class RoutePayloadCache {
  /// Bumped whenever the layout below changes.
  static const int formatVersion = 1;

  static const int _magic = 0x47424958; // 'GBIX'
  static const int _headerInts = 8;
  static const int _doubleAlignment = 8;

  final Directory directory;

  /// Mirrors the database version so that a data update invalidates old files
  /// by giving them a different name, with nothing to inspect or delete.
  final int databaseVersion;

  RoutePayloadCache(this.directory, this.databaseVersion);

  File _fileFor(int cityId) => File(
        '${directory.path}/routes_v${formatVersion}_db$databaseVersion'
        '_city$cityId.bin',
      );

  /// Reads a cached payload, or null when absent, unreadable or stale.
  Future<RouteDrawingPayload?> read(int cityId) async {
    final file = _fileFor(cityId);
    if (!file.existsSync()) return null;

    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException {
      return null;
    }

    try {
      return _decode(bytes, cityId);
    } on FormatException {
      // A truncated or mismatched file is not worth failing a city over.
      return null;
    } on RangeError {
      // Truncated before the end: treat it as a miss and fall back to the
      // database.
      return null;
    }
  }

  Future<void> write(int cityId, RouteDrawingPayload payload) async {
    // The format is positional, so a payload whose offsets do not line up with
    // its route count cannot be described. Skipping the cache costs speed, not
    // correctness, and is much better than throwing while loading a city.
    if (!_isEncodable(payload)) return;
    try {
      if (!directory.existsSync()) {
        await directory.create(recursive: true);
      }
      final file = _fileFor(cityId);
      // Write under a temporary name and rename, so a crash part way through
      // cannot leave a half-written file that would later read back as valid.
      final temp = File('${file.path}.tmp');
      await temp.writeAsBytes(_encode(cityId, payload), flush: false);
      await temp.rename(file.path);
    } on FileSystemException {
      // A cache that cannot be written only costs speed, never correctness.
    }
  }

  static bool _isEncodable(RouteDrawingPayload p) {
    final n = p.routeCount;
    return p.routeIds.length == n &&
        p.busLineIds.length == n &&
        p.busLineNames.length == n &&
        p.busLineTypes.length == n &&
        p.routeTypes.length == n &&
        p.offsets.length == n + 1 &&
        p.lats.length == p.lngs.length;
  }

  // ─── Encoding ──────────────────────────────────────────────────────────

  Uint8List _encode(int cityId, RouteDrawingPayload payload) {
    final routeCount = payload.routeCount;
    final pointCount = payload.lats.length;

    final names = _encodeStrings(payload.busLineNames);
    final types = _encodeStrings(payload.busLineTypes);
    final routeTypes = _encodeStrings(payload.routeTypes);

    final intCount = routeCount * 2 + (routeCount + 1);
    // Both the int block and the double block are read through typed views,
    // which require an 8-byte aligned start on a 64-bit VM.
    final out = Uint8List(_encodedLength(payload));
    final head = ByteData.view(out.buffer);

    var o = 0;
    head.setInt32(o, _magic, Endian.little);
    o += 4;
    head.setInt32(o, formatVersion, Endian.little);
    o += 4;
    head.setInt32(o, cityId, Endian.little);
    o += 4;
    head.setInt32(o, routeCount, Endian.little);
    o += 4;
    head.setInt32(o, pointCount, Endian.little);
    o += 4;
    head.setInt32(o, names.length, Endian.little);
    o += 4;
    head.setInt32(o, types.length, Endian.little);
    o += 4;
    head.setInt32(o, routeTypes.length, Endian.little);
    o += 4;

    out.setRange(o, o += names.length, names);
    out.setRange(o, o += types.length, types);
    out.setRange(o, o += routeTypes.length, routeTypes);
    o += _paddingTo(o);

    final ints = Int32List.view(out.buffer, o, intCount);
    var k = 0;
    for (int i = 0; i < routeCount; i++) {
      ints[k++] = payload.routeIds[i];
    }
    for (int i = 0; i < routeCount; i++) {
      ints[k++] = payload.busLineIds[i];
    }
    for (int i = 0; i <= routeCount; i++) {
      ints[k++] = payload.offsets[i];
    }
    o += intCount * 4;
    o += _paddingTo(o);

    Float64List.view(out.buffer, o, pointCount)
        .setRange(0, pointCount, payload.lats);
    o += pointCount * 8;
    Float64List.view(out.buffer, o, pointCount)
        .setRange(0, pointCount, payload.lngs);

    return out;
  }

  static int _paddingTo(int offset) =>
      (_doubleAlignment - offset % _doubleAlignment) % _doubleAlignment;

  static int _encodedLength(RouteDrawingPayload payload) {
    final routeCount = payload.routeCount;
    final pointCount = payload.lats.length;
    final intCount = routeCount * 2 + (routeCount + 1);

    var o = _headerInts * 4;
    o += _stringBlockLength(payload.busLineNames);
    o += _stringBlockLength(payload.busLineTypes);
    o += _stringBlockLength(payload.routeTypes);
    o += _paddingTo(o);
    o += intCount * 4;
    o += _paddingTo(o);
    o += pointCount * 8 * 2;
    return o;
  }

  /// Byte length of a string block: a length prefix per string, then the bytes.
  static int _stringBlockLength(List<String> values) =>
      4 * values.length +
      values.fold<int>(0, (a, v) => a + utf8.encode(v).length);

  /// Each string is written as a 4-byte little-endian length followed by its
  /// UTF-8 bytes.
  static Uint8List _encodeStrings(List<String> values) {
    final encoded = [for (final v in values) utf8.encode(v)];
    final out = Uint8List(
      encoded.fold<int>(0, (a, b) => a + 4 + b.length),
    );
    final head = ByteData.view(out.buffer);
    var o = 0;
    for (final e in encoded) {
      head.setInt32(o, e.length, Endian.little);
      o += 4;
      out.setRange(o, o += e.length, e);
    }
    return out;
  }

  // ─── Decoding ──────────────────────────────────────────────────────────

  RouteDrawingPayload _decode(Uint8List bytes, int expectedCityId) {
    final head = ByteData.view(
      bytes.buffer,
      bytes.offsetInBytes,
      bytes.lengthInBytes,
    );
    var o = 0;
    if (head.getInt32(o, Endian.little) != _magic) {
      throw const FormatException('bad magic');
    }
    o += 4;
    if (head.getInt32(o, Endian.little) != formatVersion) {
      throw const FormatException('bad version');
    }
    o += 4;
    if (head.getInt32(o, Endian.little) != expectedCityId) {
      throw const FormatException('wrong city');
    }
    o += 4;
    final routeCount = head.getInt32(o, Endian.little);
    o += 4;
    final pointCount = head.getInt32(o, Endian.little);
    o += 4;
    final namesLength = head.getInt32(o, Endian.little);
    o += 4;
    final typesLength = head.getInt32(o, Endian.little);
    o += 4;
    final routeTypesLength = head.getInt32(o, Endian.little);
    o += 4;

    final names = _decodeStrings(bytes, o, namesLength, routeCount);
    o += namesLength;
    final types = _decodeStrings(bytes, o, typesLength, routeCount);
    o += typesLength;
    final routeTypes = _decodeStrings(bytes, o, routeTypesLength, routeCount);
    o += routeTypesLength;

    o += (_doubleAlignment - o % _doubleAlignment) % _doubleAlignment;

    final intCount = routeCount * 2 + (routeCount + 1);
    final ints = Int32List.view(
      bytes.buffer,
      bytes.offsetInBytes + o,
      intCount,
    );
    o += intCount * 4;
    o += (_doubleAlignment - o % _doubleAlignment) % _doubleAlignment;

    final lats = _doubles(bytes, o, pointCount);
    o += pointCount * 8;
    final lngs = _doubles(bytes, o, pointCount);

    return RouteDrawingPayload(
      routeIds: Int32List.fromList(ints.sublist(0, routeCount)),
      busLineIds: Int32List.fromList(ints.sublist(routeCount, routeCount * 2)),
      busLineNames: names,
      busLineTypes: types,
      routeTypes: routeTypes,
      offsets: Int32List.fromList(
        ints.sublist(routeCount * 2, routeCount * 2 + routeCount + 1),
      ),
      lats: lats,
      lngs: lngs,
    );
  }

  static List<String> _decodeStrings(
    Uint8List bytes,
    int offset,
    int blockLength,
    int count,
  ) {
    final base = bytes.offsetInBytes + offset;
    final head = ByteData.view(bytes.buffer, base, blockLength);
    final out = List<String>.filled(count, '');
    var o = 0;
    for (int i = 0; i < count; i++) {
      final len = head.getInt32(o, Endian.little);
      o += 4;
      if (len < 0 || o + len > blockLength) {
        throw const FormatException('bad string block');
      }
      out[i] = utf8.decode(
        Uint8List.view(bytes.buffer, base + o, len),
      );
      o += len;
    }
    return out;
  }

  static Float64List _doubles(Uint8List bytes, int offset, int count) {
    final start = bytes.offsetInBytes + offset;
    if (start % _doubleAlignment == 0 &&
        start + count * 8 <= bytes.lengthInBytes) {
      return Float64List.view(bytes.buffer, start, count);
    }
    // Misaligned or short: copy out rather than trust the view.
    final copy = Float64List(count);
    for (int i = 0; i < count; i++) {
      copy[i] = ByteData.view(
        bytes.buffer,
        start + i * 8,
        8,
      ).getFloat64(0, Endian.little);
    }
    return copy;
  }
}
