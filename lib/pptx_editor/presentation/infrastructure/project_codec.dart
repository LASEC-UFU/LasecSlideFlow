import 'dart:convert';
import 'dart:typed_data';
import '../../models/pptx_models.dart';
import '../domain/presentation_document.dart';
import '../domain/presentation_metadata_store.dart';
import '../domain/animation_cue.dart';
import 'native_codec.dart';

class PresentationProjectCodec {
  static const schemaVersion = 1;

  String encode(PresentationDocument document) => jsonEncode({
        'schemaVersion': schemaVersion,
        'source': encodeNative(document.source),
        'metadata': document.metadata.toJson(),
        'dashboardPackages': encodeNative(document.dashboardPackages),
        'slides': [
          for (final slide in document.slides)
            {
              'id': slide.id,
              'source': encodeNative(slide.source),
              'notes': slide.notes,
              'animations': slide.animations.map((a) => a.toJson()).toList(),
              'groupRotations': slide.groupRotations
                  .map((id, rotation) => MapEntry('$id', rotation)),
              'layers': [
                for (final layer in slide.layers)
                  {...layer.describe(), 'content': encodeNative(layer.content)},
              ],
            },
        ],
      });

  PresentationDocument decode(String text) {
    try {
      final data = jsonDecode(text) as Map<String, dynamic>;
      if (data['schemaVersion'] != schemaVersion) {
        throw const FormatException('Versão de projeto não suportada.');
      }
      final source = decodeNative(data['source']) as PresentationData;
      final rawMetadata = data['metadata'];
      final metadata = rawMetadata is Map
          ? PresentationMetadataStore.decode(jsonEncode(rawMetadata))
          : null;
      final rawDashboardPackages = data['dashboardPackages'];
      final dashboardPackages = rawDashboardPackages is Map
          ? Map<String, Uint8List>.unmodifiable({
              for (final entry in rawDashboardPackages.entries)
                entry.key as String:
                    base64Decode(entry.value as String).asUnmodifiableView(),
            })
          : source.lazecResources;
      if (!source.slideWidthEmu.isFinite ||
          source.slideWidthEmu <= 0 ||
          !source.slideHeightEmu.isFinite ||
          source.slideHeightEmu <= 0) {
        throw const FormatException('Dimensões inválidas.');
      }
      final ids = <String>{};
      String id(Object? value) {
        if (value is! String || value.isEmpty || !ids.add(value)) {
          throw const FormatException('ID vazio ou duplicado.');
        }
        return value;
      }

      double number(
        Map<String, dynamic> m,
        String key, {
        double? min,
        double? max,
      }) {
        final v = m[key];
        if (v is! num ||
            !v.isFinite ||
            (min != null && v < min) ||
            (max != null && v > max)) {
          throw FormatException('Valor inválido: $key');
        }
        return v.toDouble();
      }

      Map<int, double> groupRotations(Object? raw) {
        if (raw == null) return const {};
        if (raw is! Map) {
          throw const FormatException('Rotações de grupo inválidas.');
        }
        final rotations = <int, double>{};
        for (final entry in raw.entries) {
          final groupId = int.tryParse('${entry.key}');
          final angle = entry.value;
          if (groupId == null ||
              groupId >= 0 ||
              angle is! num ||
              !angle.isFinite ||
              angle < 0 ||
              angle >= 360) {
            throw const FormatException('Rotação de grupo inválida.');
          }
          rotations[groupId] = angle.toDouble();
        }
        return rotations;
      }

      final document = PresentationDocument(
        source: source,
        metadata: metadata,
        dashboardPackages: dashboardPackages,
        slides: [
          for (final raw in data['slides'] as List)
            PresentationSlide(
              id: id(raw['id']),
              source: decodeNative(raw['source']) as SlideData,
              notes: raw['notes'] as String,
              animations: [
                for (final cue in raw['animations'] as List? ?? [])
                  AnimationCue.fromJson(cue as Map<String, dynamic>),
              ],
              groupRotations: groupRotations(raw['groupRotations']),
              layers: [
                for (final item in raw['layers'] as List)
                  PresentationLayer(
                    id: id(item['id']),
                    content: decodeNative(item['content']) as SlideElement,
                    x: number(item, 'x'),
                    y: number(item, 'y'),
                    width: number(item, 'width', min: 0),
                    height: number(item, 'height', min: 0),
                    rotation: number(item, 'rotation'),
                    opacity: number(item, 'opacity', min: 0, max: 1),
                    visible: item['visible'] as bool,
                    locked: item['locked'] as bool,
                    nativeSourceSlideIndex:
                        item['nativeSourceSlideIndex'] as int?,
                  ),
              ],
            ),
        ],
      );
      for (final slide in document.slides) {
        final layerIds = slide.layers.map((e) => e.id).toSet();
        for (final groupId in slide.groupRotations.keys) {
          if (slide.layers
                  .where((layer) => layer.content.groupIds.contains(groupId))
                  .length <
              2) {
            throw const FormatException(
                'Grupo rotacionado sem membros suficientes.');
          }
        }
        for (final layer in slide.layers) {
          final sourceIndex = layer.nativeSourceSlideIndex;
          if (sourceIndex != null &&
              (sourceIndex < 0 || sourceIndex >= source.slides.length)) {
            throw const FormatException('Origem nativa de camada inválida.');
          }
        }
        for (final cue in slide.animations) {
          id(cue.id);
          if (!layerIds.contains(cue.elementId)) {
            throw const FormatException('Animação referencia camada ausente.');
          }
        }
      }
      return document;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Estrutura do projeto inválida.');
    }
  }
}
