import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../domain/presentation_metadata_store.dart';

/// OPC identifiers for the SlideFlow metadata part. The relationship connects
/// the part to the presentation; the metadata part carries slide identities
/// and the typed activity manifest.
class PptxMetadataPart {
  static const customXmlRelationshipType =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships/customXml';
  static const customXmlPropsRelationshipType =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships/customXmlProps';
  static const metadataNamespace = 'urn:lazec:presentation-metadata:v1';
  static const dashboardNamespace = 'urn:lazec:dashboard-package:v1';
  static const customXmlMetadataRoot = 'presentationMetadata';
  static const customXmlDashboardRoot = 'dashboardPackage';
  static const itemPropsContentType =
      'application/vnd.openxmlformats-officedocument.customXmlProperties+xml';
  static const partPath = 'ppt/lazec/metadata.json';
  static const relationshipType =
      'urn:lazec:relationships/presentation-metadata:v1';
  static const contentType = 'application/vnd.lazec.presentation-metadata+json';
  static const dashboardRelationshipType =
      'urn:lazec:relationships/dashboard-package:v1';
  static const dashboardContentType = 'application/vnd.lazec.dashboard+zip';
  static const dashboardPartPrefix = 'ppt/lazec/dashboards/';
  static const dashboardPartSuffix = '.lazecdashboard';
  static const format = 'lazec-presentation-metadata';
  static const formatVersion = 1;

  final PresentationMetadataStore store;
  final Map<int, String> slideIds;

  PptxMetadataPart({
    required this.store,
    required Map<int, String> slideIds,
  }) : slideIds = Map.unmodifiable(slideIds);

  Map<String, Object?> toJson() => {
        'format': format,
        'formatVersion': formatVersion,
        'metadataStore': store.toJson(),
        'slideIds': {
          for (final entry in slideIds.entries)
            entry.key.toString(): entry.value,
        },
      };

  Uint8List encode() => Uint8List.fromList(utf8.encode(jsonEncode(toJson())));

  /// Stores the versioned JSON envelope inside a standard OPC custom XML part.
  /// The base64 text keeps the existing JSON schema byte-for-byte stable while
  /// allowing PowerPoint to recognize and preserve the part as customer data.
  Uint8List encodeCustomXml() => Uint8List.fromList(utf8.encode(
        '<lz:$customXmlMetadataRoot xmlns:lz="$metadataNamespace" encoding="base64">'
        '${base64Encode(encode())}</lz:$customXmlMetadataRoot>',
      ));

  factory PptxMetadataPart.decode(Uint8List bytes) {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map ||
        decoded['format'] != format ||
        decoded['formatVersion'] != formatVersion ||
        decoded['metadataStore'] is! Map ||
        decoded['slideIds'] is! Map) {
      throw const FormatException('Invalid Lazec PPTX metadata part.');
    }
    final rawIds = decoded['slideIds'] as Map;
    final slideIds = <int, String>{};
    for (final entry in rawIds.entries) {
      final nativeId = int.tryParse('${entry.key}');
      final stableId = entry.value;
      if (nativeId == null ||
          nativeId < 256 ||
          stableId is! String ||
          stableId.isEmpty ||
          slideIds.containsKey(nativeId) ||
          slideIds.values.contains(stableId)) {
        throw const FormatException('Invalid Lazec slide identity map.');
      }
      slideIds[nativeId] = stableId;
    }
    return PptxMetadataPart(
      store: PresentationMetadataStore.decode(
        jsonEncode(decoded['metadataStore']),
      ),
      slideIds: slideIds,
    );
  }

  factory PptxMetadataPart.decodeCustomXml(Uint8List bytes) {
    final root = XmlDocument.parse(utf8.decode(bytes)).rootElement;
    if (root.name.local != customXmlMetadataRoot ||
        root.name.namespaceUri != metadataNamespace ||
        root.getAttribute('encoding') != 'base64') {
      throw const FormatException('Invalid Lazec custom XML metadata part.');
    }
    final decoded = base64Decode(root.innerText.trim());
    return PptxMetadataPart.decode(Uint8List.fromList(decoded));
  }

  static Uint8List encodeDashboardCustomXml({
    required String packageId,
    required String sha256,
    required Uint8List packageBytes,
  }) {
    if (packageId.isEmpty ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(sha256)) {
      throw const FormatException('Invalid dashboard custom XML identity.');
    }
    final escapedPackageId = packageId
        .replaceAll('&', '&amp;')
        .replaceAll('"', '&quot;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll("'", '&apos;');
    return Uint8List.fromList(utf8.encode(
      '<lz:$customXmlDashboardRoot xmlns:lz="$dashboardNamespace" '
      'packageId="$escapedPackageId" sha256="$sha256">'
      '<lz:archive encoding="base64">${base64Encode(packageBytes)}'
      '</lz:archive></lz:$customXmlDashboardRoot>',
    ));
  }

  static (String, String, Uint8List) decodeDashboardCustomXml(
      Uint8List bytes) {
    final root = XmlDocument.parse(utf8.decode(bytes)).rootElement;
    final packageId = root.getAttribute('packageId');
    final hash = root.getAttribute('sha256');
    final archive = root.children
        .whereType<XmlElement>()
        .where((element) =>
            element.name.local == 'archive' &&
            element.name.namespaceUri == dashboardNamespace)
        .firstOrNull;
    if (root.name.local != customXmlDashboardRoot ||
        root.name.namespaceUri != dashboardNamespace ||
        packageId == null ||
        packageId.isEmpty ||
        hash == null ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
        archive?.getAttribute('encoding') != 'base64') {
      throw const FormatException('Invalid Lazec dashboard custom XML part.');
    }
    return (
      packageId,
      hash,
      Uint8List.fromList(base64Decode(archive!.innerText.trim())),
    );
  }

  static String? relationshipTarget(XmlDocument relationships) {
    for (final relation in relationships.descendants
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'Relationship')) {
      if (relation.getAttribute('Type') == relationshipType) {
        return relation.getAttribute('Target');
      }
    }
    return null;
  }
}
