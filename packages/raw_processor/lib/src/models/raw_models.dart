import 'dart:typed_data';

/// Bayer Color Filter Array (CFA) 2x2 mosaic arrangement.
enum BayerPattern {
  rggb,
  bggr,
  grbg,
  gbrg,
}

/// Supported Bayer demosaicing algorithms.
enum DemosaicAlgorithm {
  bilinear,
  malvarHeCutler,
}

/// White balance preset options for RAW rendering.
enum WhiteBalancePreset {
  asShot,
  auto,
  daylight,
  cloudy,
  tungsten,
}

/// Output image container formats for rendered RAW exports.
enum RawOutputFormat {
  jpeg,
  png,
  tiff,
}

/// User-configurable RAW development & demosaic parameters.
class RawRenderOptions {
  const RawRenderOptions({
    this.demosaicAlgorithm = DemosaicAlgorithm.malvarHeCutler,
    this.whiteBalance = WhiteBalancePreset.asShot,
    this.exposureEv = 0.0,
    this.contrast = 1.05,
    this.saturation = 1.08,
    this.outputFormat = RawOutputFormat.jpeg,
    this.jpegQuality = 94,
    this.useEmbeddedPreviewFallback = true,
  });

  final DemosaicAlgorithm demosaicAlgorithm;
  final WhiteBalancePreset whiteBalance;
  final double exposureEv;
  final double contrast;
  final double saturation;
  final RawOutputFormat outputFormat;
  final int jpegQuality;
  final bool useEmbeddedPreviewFallback;
}

/// Parsed metadata and raw stream pointers extracted from a Nikon NEF container.
class NefMetadata {
  const NefMetadata({
    required this.width,
    required this.height,
    required this.bitsPerSample,
    required this.compression,
    required this.cfaPattern,
    required this.stripOffsets,
    required this.stripByteCounts,
    required this.make,
    required this.model,
    this.isLittleEndian = true,
    this.wbMultipliers = const [1.95, 1.0, 1.0, 1.35],
    this.blackLevel = 0,
    this.whiteLevel = 16383,
    this.nefCompressionCode,
    this.linearizationCurveBytes,
    this.embeddedPreviewOffset,
    this.embeddedPreviewLength,
  });

  final int width;
  final int height;
  final int bitsPerSample;
  final int compression;
  final BayerPattern cfaPattern;
  final List<int> stripOffsets;
  final List<int> stripByteCounts;
  final String make;
  final String model;
  final bool isLittleEndian;

  /// WB gains in [R, G1, G2, B] order.
  final List<double> wbMultipliers;
  final int blackLevel;
  final int whiteLevel;
  final int? nefCompressionCode;
  final Uint8List? linearizationCurveBytes;
  final int? embeddedPreviewOffset;
  final int? embeddedPreviewLength;

  bool get hasRawStream =>
      width > 0 && height > 0 && stripOffsets.isNotEmpty && stripByteCounts.isNotEmpty;
}

/// Decompressed 2D CFA Bayer sensor frame ready for demosaicing.
class DecodedBayerFrame {
  const DecodedBayerFrame({
    required this.width,
    required this.height,
    required this.bitsPerSample,
    required this.cfaPattern,
    required this.pixels,
    this.blackLevel = 0,
    this.whiteLevel = 16383,
    this.wbMultipliers = const [1.95, 1.0, 1.0, 1.35],
  });

  final int width;
  final int height;
  final int bitsPerSample;
  final BayerPattern cfaPattern;
  final Uint16List pixels;
  final int blackLevel;
  final int whiteLevel;
  final List<double> wbMultipliers;
}

/// Final rendered RGB output returned by [RawProcessor].
class RawRenderResult {
  const RawRenderResult({
    required this.encodedBytes,
    required this.width,
    required this.height,
    required this.format,
    required this.demosaicedFromRaw,
    required this.elapsedMs,
    this.metadata,
  });

  final Uint8List encodedBytes;
  final int width;
  final int height;
  final RawOutputFormat format;
  final bool demosaicedFromRaw;
  final int elapsedMs;
  final NefMetadata? metadata;
}
