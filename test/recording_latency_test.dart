import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/sound/recording_latency.dart';

/// A recording of the chirps starting after [start] milliseconds, with an echo and [noise].
Uint8List record({required int start, double volume = .2, int noise = 300}) {
  const lead = 1000;
  final random = Random(1);
  final chirps = ByteData.sublistView(RecordingLatency.createChirps(), 44);
  final count = chirps.lengthInBytes ~/ 2;
  final output = ByteData(44 + (count + lead * 48) * 2);
  int chirpAt(int i) => i < 0 || i >= count ? 0 : chirps.getInt16(i * 2, Endian.little);
  for (var i = 0; i < count + lead * 48; i++) {
    final position = i - start * 48;
    final sound = chirpAt(position) * volume + chirpAt(position - 600) * volume * .5;
    output.setInt16(44 + i * 2, (sound + (random.nextDouble() * 2 - 1) * noise).round(), Endian.little);
  }
  return output.buffer.asUint8List();
}

void main() {
  const offset = Duration(milliseconds: 250);

  for (final latency in [-120, 0, 37, 390]) {
    test("finds a latency of $latency ms", () {
      expect(RecordingLatency.findLatency(record(start: 250 + latency), offset), closeTo(latency, 1));
    });
  }

  test("finds quiet chirps in noise", () {
    expect(RecordingLatency.findLatency(record(start: 300, volume: .03, noise: 600), offset), closeTo(50, 1));
  });

  test("finds nothing without chirps", () {
    expect(RecordingLatency.findLatency(record(start: 250, volume: 0), offset), isNull);
    expect(RecordingLatency.findLatency(record(start: 250, volume: 0, noise: 0), offset), isNull);
  });
}
