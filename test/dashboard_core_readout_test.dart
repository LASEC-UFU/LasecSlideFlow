import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/dashboard_core_readout.dart';

void main() {
  test('decodes a scalar readout using the Core little-endian ABI', () {
    final bytes = ByteData(8)..setFloat64(0, 4.25, Endian.little);
    expect(
      DashboardCoreReadout.decodeHexState(
        bytes.buffer
            .asUint8List()
            .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
            .join(),
        const {'kind': 'scalar'},
      ),
      4.25,
    );
  });

  test(
      'decodes all declared channel values and ignores the opaque history tail',
      () {
    final bytes = ByteData(24)
      ..setFloat64(0, 1.5, Endian.little)
      ..setFloat64(8, -2.0, Endian.little)
      ..setUint64(16, 123, Endian.little);
    expect(
      DashboardCoreReadout.decodeHexState(
        bytes.buffer
            .asUint8List()
            .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
            .join(),
        const {'kind': 'channelHistory', 'channels': 2},
      ),
      [1.5, -2.0],
    );
  });

  test('rejects unsupported formats, malformed hex, and truncated states', () {
    expect(
        DashboardCoreReadout.isFormatValid(const {'kind': 'scalar'}), isTrue);
    expect(
        DashboardCoreReadout.isFormatValid(
            const {'kind': 'channelHistory', 'channels': 33}),
        isFalse);
    expect(
      () => DashboardCoreReadout.decodeHexState(
          'not-hex', const {'kind': 'scalar'}),
      throwsFormatException,
    );
    expect(
      () =>
          DashboardCoreReadout.decodeHexState('0102', const {'kind': 'scalar'}),
      throwsFormatException,
    );
  });

  test('decodes every timestamped Oscope sample from a channel delta', () {
    // one latest-value double, count=2, then two {uint64 ns, double} samples
    final bytes = ByteData(8 + 4 + 2 * 16)
      ..setFloat64(0, 3.5, Endian.little)
      ..setUint32(8, 2, Endian.little)
      ..setUint64(12, 1000000, Endian.little)
      ..setFloat64(20, 2.5, Endian.little)
      ..setUint64(28, 2000000, Endian.little)
      ..setFloat64(36, 3.5, Endian.little);
    final result = DashboardCoreReadout.decodeChannelHistoryHexState(
      bytes.buffer
          .asUint8List()
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join(),
      1,
    );
    expect(result.latest, [3.5]);
    expect(result.samples, [
      [
        [1000000, 2.5],
        [2000000, 3.5]
      ]
    ]);
    expect(result.latestNs, 2000000);
  });

  test('uses an exact legacy Oscope snapshot without inventing history', () {
    final bytes = ByteData(32)
      ..setFloat64(0, 1.0, Endian.little)
      ..setFloat64(8, 2.0, Endian.little)
      ..setFloat64(16, 3.0, Endian.little)
      ..setFloat64(24, 4.0, Endian.little);
    final encoded = bytes.buffer
        .asUint8List()
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    final result =
        DashboardCoreReadout.decodeChannelHistoryOrSnapshotHexState(encoded, 4);
    expect(result.latest, [1.0, 2.0, 3.0, 4.0]);
    expect(result.samples, [[], [], [], []]);
    expect(result.latestNs, isNull);
    expect(result.snapshotFallback, isTrue);
  });

  test('does not treat malformed timestamped history as a legacy snapshot', () {
    final bytes = ByteData(12)
      ..setFloat64(0, 3.5, Endian.little)
      ..setUint32(8, 1, Endian.little);
    final encoded = bytes.buffer
        .asUint8List()
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    expect(
      () => DashboardCoreReadout.decodeChannelHistoryOrSnapshotHexState(
          encoded, 1),
      throwsFormatException,
    );
  });

  test('rejects a malformed timestamped Oscope sample count', () {
    final bytes = ByteData(12)
      ..setFloat64(0, 3.5, Endian.little)
      ..setUint32(8, 1, Endian.little);
    final encoded = bytes.buffer
        .asUint8List()
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    expect(
      () => DashboardCoreReadout.decodeChannelHistoryHexState(encoded, 1),
      throwsFormatException,
    );
  });
}
