import 'dart:typed_data';

/// Decodes only the small, catalog-declared readout prefix of a LasecSimul
/// component state. The package cannot choose arbitrary offsets or encodings.
class DashboardCoreReadout {
  static const maxStateHexLength = 2 * 1024 * 1024;

  static bool isFormatValid(Map<String, Object?> format) {
    switch (format['kind']) {
      case 'scalar':
        return format.keys.toSet().difference({'kind'}).isEmpty;
      case 'channelHistory':
      case 'bitmaskHistory':
      case 'vectorHistory':
        final channels = format['channels'];
        return format.keys.toSet().difference({'kind', 'channels'}).isEmpty &&
            channels is int &&
            channels >= 1 &&
            channels <= 32;
      default:
        return false;
    }
  }

  static Object decodeHexState(Object? encoded, Map<String, Object?> format) {
    if (encoded is! String ||
        encoded.length > maxStateHexLength ||
        encoded.length.isOdd ||
        !RegExp(r'^[a-fA-F0-9]*$').hasMatch(encoded) ||
        !isFormatValid(format)) {
      throw const FormatException('Missing or invalid Core component state.');
    }
    final bytes = Uint8List.fromList(List<int>.generate(
      encoded.length ~/ 2,
      (i) => int.parse(encoded.substring(i * 2, i * 2 + 2), radix: 16),
    ));
    final data = ByteData.sublistView(bytes);
    switch (format['kind']) {
      case 'scalar':
        if (bytes.length < 8) {
          throw const FormatException('Truncated scalar Core readout.');
        }
        final value = data.getFloat64(0, Endian.little);
        if (!value.isFinite) {
          throw const FormatException('Non-finite scalar Core readout.');
        }
        return value;
      case 'channelHistory':
        final channels = format['channels'] as int;
        if (bytes.length < channels * 8) {
          throw const FormatException('Truncated multichannel Core readout.');
        }
        final values = List<double>.generate(
          channels,
          (i) => data.getFloat64(i * 8, Endian.little),
        );
        if (values.any((value) => !value.isFinite)) {
          throw const FormatException('Non-finite multichannel Core readout.');
        }
        return values;
      case 'bitmaskHistory':
      case 'vectorHistory':
        if (bytes.length < 4) {
          throw const FormatException('Truncated digital Core readout.');
        }
        return data.getUint32(0, Endian.little);
      default:
        throw const FormatException('Unsupported Core readout format.');
    }
  }

  /// Decodes an Oscope state (or delta) without throwing away its solver
  /// timestamps. The Core layout is channel-major: latest values, count, then
  /// `{uint64 timestampNs, float64 value}` for each sample in each channel.
  static ({List<double> latest, List<List<List<num>>> samples, int? latestNs})
      decodeChannelHistoryHexState(Object? encoded, int channels) {
    if (channels < 1 ||
        channels > 32 ||
        encoded is! String ||
        encoded.length > maxStateHexLength ||
        encoded.length.isOdd ||
        !RegExp(r'^[a-fA-F0-9]*$').hasMatch(encoded)) {
      throw const FormatException('Invalid Core channel history.');
    }
    final bytes = Uint8List.fromList(List<int>.generate(
      encoded.length ~/ 2,
      (i) => int.parse(encoded.substring(i * 2, i * 2 + 2), radix: 16),
    ));
    final header = channels * 8;
    if (bytes.length < header + 4) {
      throw const FormatException('Truncated Core channel history.');
    }
    final data = ByteData.sublistView(bytes);
    final count = data.getUint32(header, Endian.little);
    final expectedLength = header + 4 + count * channels * 16;
    if (expectedLength != bytes.length) {
      throw const FormatException('Inconsistent Core channel history size.');
    }
    final latest = List<double>.generate(
        channels, (i) => data.getFloat64(i * 8, Endian.little));
    if (latest.any((value) => !value.isFinite)) {
      throw const FormatException('Non-finite Core channel value.');
    }
    final samples = <List<List<num>>>[];
    var offset = header + 4;
    int? latestNs;
    for (var channel = 0; channel < channels; channel++) {
      final channelSamples = <List<num>>[];
      for (var i = 0; i < count; i++) {
        final timestampNs = data.getUint64(offset, Endian.little);
        final value = data.getFloat64(offset + 8, Endian.little);
        if (!value.isFinite) {
          throw const FormatException('Non-finite Core history sample.');
        }
        channelSamples.add([timestampNs, value]);
        if (channel == 0) latestNs = timestampNs;
        offset += 16;
      }
      samples.add(channelSamples);
    }
    return (latest: latest, samples: samples, latestNs: latestNs);
  }

  /// Accepts the legacy Oscope state containing only the latest value per
  /// channel. It is recognized only by its exact legacy byte length; truncated
  /// or otherwise malformed timestamped history remains an error.
  static ({
    List<double> latest,
    List<List<List<num>>> samples,
    int? latestNs,
    bool snapshotFallback,
  }) decodeChannelHistoryOrSnapshotHexState(Object? encoded, int channels) {
    if (encoded is String &&
        channels >= 1 &&
        channels <= 32 &&
        encoded.length == channels * 16) {
      final latest = decodeHexState(encoded, {
        'kind': 'channelHistory',
        'channels': channels,
      }) as List<double>;
      return (
        latest: latest,
        samples: List.generate(channels, (_) => <List<num>>[]),
        latestNs: null,
        snapshotFallback: true,
      );
    }
    final decoded = decodeChannelHistoryHexState(encoded, channels);
    return (
      latest: decoded.latest,
      samples: decoded.samples,
      latestNs: decoded.latestNs,
      snapshotFallback: false,
    );
  }
}
