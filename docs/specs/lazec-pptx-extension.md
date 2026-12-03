# Lazec PPTX Extension Specification v1

Status: **implemented with PresentationML custom XML parts; end-to-end round-trip verified through Microsoft PowerPoint 16.0 build 20527**. This is one Office build and does not establish compatibility with every PowerPoint release or third-party presentation editor.

## Compatibility rule

A conforming file remains an ordinary OPC/Open XML PresentationML package. Lazec data is stored in standard custom XML data parts associated with the Presentation part. Dashboard archives are carried as base64 text in their own custom XML data parts, so the `.pptx` is self-contained and does not need a sibling `.lazecdashboard` at open or run time. No Lazec executable content is written into slide XML. A host without Lazec continues to display the ordinary picture fallback; interactive execution requires an explicit Lazec host action.

## Parts and relationships

| Part | Content type | Relationship |
|---|---|---|
| `customXml/itemN.xml` metadata envelope | `application/xml` | standard `.../relationships/customXml` from the Presentation part |
| `customXml/itemN.xml` dashboard envelope | `application/xml` | standard `.../relationships/customXml` from the Presentation part |
| `customXml/itemPropsN.xml` | `application/vnd.openxmlformats-officedocument.customXmlProperties+xml` | standard `.../relationships/customXmlProps` from its custom XML part |

All custom XML data parts are direct children in the Presentation part's standard `customXml` relationship collection. The metadata part and package parts are siblings; the metadata activity's `packageId` and SHA-256 identify the correct dashboard envelope. The dashboard envelope repeats both identifiers and contains the complete `.lazecdashboard` archive as base64. No product-specific relationship type is required. Each custom XML data part has its own `datastoreItem` with a unique GUID and a schema reference to `urn:lazec:presentation-metadata:v1` or `urn:lazec:dashboard-package:v1`. `[Content_Types].xml` uses the standard XML default and the custom XML properties override.

The metadata XML envelope is:

```xml
<lz:presentationMetadata xmlns:lz="urn:lazec:presentation-metadata:v1" encoding="base64">BASE64_UTF8_METADATA_JSON</lz:presentationMetadata>
```

The dashboard XML envelope is:

```xml
<lz:dashboardPackage xmlns:lz="urn:lazec:dashboard-package:v1"
                     packageId="..." sha256="...">
  <lz:archive encoding="base64">BASE64_LAZECDASHBOARD_ARCHIVE</lz:archive>
</lz:dashboardPackage>
```

Metadata JSON remains schema v1: `format: lazec-presentation-metadata`, `formatVersion: 1`, `metadataStore`, and a `slideIds` map from native `p:sldId/@id` to persistent Lazec slide ID. Activities refer only to persistent IDs, never slide order. Dashboard hashes are recomputed over the decoded archive and must match both the envelope and activity record. The package manifest's `packageId` must also match.

## Legacy reading and migration

The reader continues to parse the earlier SlideFlow-specific `ppt/lazec/metadata.json` and binary dashboard parts for existing decks. The writer replaces recognized legacy Lazec parts with the standard custom XML representation on the next save. Unrelated custom XML parts and relationships are preserved. Unknown package parts are preserved unless a SlideFlow editing operation explicitly replaces that part.

## Fallback and execution

The dashboard package contains `preview.png`. SlideFlow imports it as a normal DrawingML picture in the associated slide and also stores the complete package in custom XML. The image is a non-executable fallback. SlideFlow launches interactive content only through an explicit presenter action and a supported host provider. PowerPoint opened and saved a deck produced by the production SlideFlow writer; the SlideFlow parser then recovered the metadata, activity, matching dashboard archive/hash, and ordinary PNG fallback image. Opening in PowerPoint without SlideFlow and preserving the image is verified in this local round trip. Copying slides between decks and third-party editor behavior remain unverified.

## Reader/writer requirements

1. Reject duplicate or ambiguous Lazec metadata envelopes and malformed package targets.
2. Enforce archive size, file count, path, hash, manifest and package relationship limits before execution.
3. Preserve unrecognized metadata activity types and unrelated OPC parts byte-for-byte where the writer does not edit them.
4. On invalid Lazec metadata, retain the ordinary deck view, surface a repair warning and refuse a save that would overwrite the invalid metadata silently.
5. Package identity must be derived from the activity's `packageId` and SHA-256, not from the position or ordering of custom XML parts.
6. Import, replacement and PPTX save are transactional; the previous valid fallback remains if validation fails.

## Verification status

`flutter test test/pptx_document_writer_test.dart` passes, including custom XML package/metadata round-trip and invalid metadata refusal. The end-to-end dashboard PPTX integration test passed, and the produced PPTX was opened and saved through Microsoft PowerPoint 16.0 build 20527; `test/dashboard_powerpoint_roundtrip_test.dart` then passed against the Office-saved file and verified package bytes/hash, activity, and fallback PNG. These checks do not establish behavior after slide copy/paste or Save As in other Office builds.
