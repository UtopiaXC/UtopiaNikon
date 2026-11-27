import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'demosaic/bayer_demosaic.dart';
import 'demosaic/tone_pipeline.dart';
import 'models/raw_models.dart';
import 'nef/nikon_decompressor.dart';
import 'nef/tiff_reader.dart';

/// High-level facade for NEF inspection, preview extraction, Bayer demosaicing,
/// and rendered RAW export. Designed to execute cleanly inside `Isolate.run`.
abstract final class RawProcessor {
  static NefMetadata inspectNef(Uint8List nefBytes) {
    return NefTiffReader(nefBytes).parse();
  }

  /// Extracts the largest embedded JPEG preview inside a NEF file, if present.
  static Uint8List? extractEmbeddedPreview(Uint8List nefBytes) {
    final meta = inspectNef(nefBytes);
    final off = meta.embeddedPreviewOffset;
    final len = meta.embeddedPreviewLength;
    if (off == null || len == null || off + len > nefBytes.length) {
      return null;
    }
    return Uint8List.sublistView(nefBytes, off, off + len);
  }

  /// Performs full CFA decompression + Bayer demosaicing + tone rendering on a NEF file.
  static RawRenderResult renderNef(
    Uint8List nefBytes, {
    RawRenderOptions options = const RawRenderOptions(),
  }) {
    final sw = Stopwatch()..start();
    final meta = inspectNef(nefBytes);

    try {
      final bayer = NikonNefDecompressor.decompress(nefBytes, meta);
      final linearRgb = BayerDemosaic.demosaic(
        bayer,
        algorithm: options.demosaicAlgorithm,
      );
      final encoded = TonePipeline.renderAndEncode(
        linearRgb: linearRgb,
        width: bayer.width,
        height: bayer.height,
        asShotWb: bayer.wbMultipliers,
        options: options,
      );
      sw.stop();
      return RawRenderResult(
        encodedBytes: encoded,
        width: bayer.width,
        height: bayer.height,
        format: options.outputFormat,
        demosaicedFromRaw: true,
        elapsedMs: sw.elapsedMilliseconds,
        metadata: meta,
      );
    } catch (_) {
      if (options.useEmbeddedPreviewFallback &&
          meta.embeddedPreviewOffset != null &&
          meta.embeddedPreviewLength != null) {
        final previewBytes = Uint8List.sublistView(
          nefBytes,
          meta.embeddedPreviewOffset!,
          meta.embeddedPreviewOffset! + meta.embeddedPreviewLength!,
        );
        final decoded = img.decodeJpg(previewBytes);
        if (decoded != null) {
          final reencoded = switch (options.outputFormat) {
            RawOutputFormat.jpeg => previewBytes,
            RawOutputFormat.png => Uint8List.fromList(img.encodePng(decoded)),
            RawOutputFormat.tiff => Uint8List.fromList(img.encodeTiff(decoded)),
          };
          sw.stop();
          return RawRenderResult(
            encodedBytes: reencoded,
            width: decoded.width,
            height: decoded.height,
            format: options.outputFormat,
            demosaicedFromRaw: false,
            elapsedMs: sw.elapsedMilliseconds,
            metadata: meta,
          );
        }
      }
      rethrow;
    }
  }

  /// Demosaics and renders an already-decoded [DecodedBayerFrame].
  static RawRenderResult renderBayerFrame(
    DecodedBayerFrame frame, {
    RawRenderOptions options = const RawRenderOptions(),
  }) {
    final sw = Stopwatch()..start();
    final linearRgb = BayerDemosaic.demosaic(
      frame,
      algorithm: options.demosaicAlgorithm,
    );
    final encoded = TonePipeline.renderAndEncode(
      linearRgb: linearRgb,
      width: frame.width,
      height: frame.height,
      asShotWb: frame.wbMultipliers,
      options: options,
    );
    sw.stop();
    return RawRenderResult(
      encodedBytes: encoded,
      width: frame.width,
      height: frame.height,
      format: options.outputFormat,
      demosaicedFromRaw: true,
      elapsedMs: sw.elapsedMilliseconds,
    );
  }
}
