// Run once before building:
//   dart run tool/encrypt_db.dart
//
// Takes assets/data/gatabus.db and XOR-encrypts it in place
// using the same key used at runtime to decrypt.

import 'dart:io';
import 'dart:typed_data';

const _key = <int>[0x4A, 0x67, 0x42, 0x75, 0x39, 0x6D, 0x58, 0x71]; // JgBu9mXq

void main() {
  final file = File('assets/data/gatabus.db');
  if (!file.existsSync()) {
    print('assets/data/gatabus.db not found');
    exit(1);
  }
  final bytes = file.readAsBytesSync();
  final out = Uint8List(bytes.length);
  for (var i = 0; i < bytes.length; i++) {
    out[i] = bytes[i] ^ _key[i % _key.length];
  }
  file.writeAsBytesSync(out, flush: true);
  print('Done – ${bytes.length} bytes encrypted.');
}
