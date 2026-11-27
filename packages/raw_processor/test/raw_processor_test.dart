import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:raw_processor/raw_processor.dart';
import 'package:test/test.dart';

void main() {
  group('Bayer Demosaic & Tone Pipeline', () {
    test('Malvar-He-Cutler and Bilinear demosaic render synthetic RGGB Bayer pattern to JPEG/PNG/TIFF', () {
      const width = 32;
      const height = 24;
      final pixels = Uint16List(width * height);

      // Left half red-dominant, right half blue-dominant RGGB sensor data
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final ch = BayerDemosaic.channelAt(x, y, BayerPattern.rggb);
          final isLeft = x < width ~/ 2;
          if (isLeft) {
            pixels[y * width + x] = switch (ch) {
              0 => 12000, // R
              1 => 3000, // G
              _ => 1000, // B
            };
          } else {
            pixels[y * width + x] = switch (ch) {
              0 => 1000,
              1 => 3500,
              _ => 13000,
            };
          }
        }
      }

      final frame = DecodedBayerFrame(
        width: width,
        height: height,
        bitsPerSample: 14,
        cfaPattern: BayerPattern.rggb,
        pixels: pixels,
        blackLevel: 0,
        whiteLevel: 16383,
        wbMultipliers: const [1.0, 1.0, 1.0, 1.0],
      );

      final mhcJpg = RawProcessor.renderBayerFrame(
        frame,
        options: const RawRenderOptions(
          demosaicAlgorithm: DemosaicAlgorithm.malvarHeCutler,
          whiteBalance: WhiteBalancePreset.asShot,
          outputFormat: RawOutputFormat.jpeg,
        ),
      );
      expect(mhcJpg.demosaicedFromRaw, isTrue);
      expect(mhcJpg.width, width);
      expect(mhcJpg.height, height);
      final decoded = img.decodeJpg(mhcJpg.encodedBytes);
      expect(decoded, isNotNull);
      final leftPixel = decoded!.getPixel(4, 12);
      final rightPixel = decoded.getPixel(26, 12);
      expect(leftPixel.r, greaterThan(leftPixel.b));
      expect(rightPixel.b, greaterThan(rightPixel.r));

      final pngRes = RawProcessor.renderBayerFrame(
        frame,
        options: const RawRenderOptions(
          demosaicAlgorithm: DemosaicAlgorithm.bilinear,
          outputFormat: RawOutputFormat.png,
        ),
      );
      expect(img.decodePng(pngRes.encodedBytes), isNotNull);

      final tiffRes = RawProcessor.renderBayerFrame(
        frame,
        options: const RawRenderOptions(
          outputFormat: RawOutputFormat.tiff,
        ),
      );
      expect(img.decodeTiff(tiffRes.encodedBytes), isNotNull);
    });

    test('parses uncompressed 16-bit TIFF CFA container via NefTiffReader', () {
      const w = 8;
      const h = 8;
      final tiff = _buildMinimalCfaTiff(w: w, h: h);
      final meta = NefTiffReader(tiff).parse();
      expect(meta.width, w);
      expect(meta.height, h);
      expect(meta.bitsPerSample, 16);
      expect(meta.compression, 1);
      expect(meta.hasRawStream, isTrue);

      final rendered = RawProcessor.renderNef(
        tiff,
        options: const RawRenderOptions(outputFormat: RawOutputFormat.png),
      );
      expect(rendered.demosaicedFromRaw, isTrue);
      expect(rendered.width, w);
      expect(rendered.height, h);
    });
  });
}

Uint8List _buildMinimalCfaTiff({required int w, required int h}) {
  // Header (8) + IFD0 (2 + 7*12 + 4 = 90) + CFA pattern (4) + Pixel data (w*h*2)
  const ifdOffset = 8;
  const entryCount = 7;
  const cfaOffset = ifdOffset + 2 + entryCount * 12 + 4;
  const pixelOffset = cfaOffset + 4;
  final totalBytes = pixelOffset + w * h * 2;
  final bytes = Uint8List(totalBytes);
  final bd = ByteData.sublistView(bytes);

  // Little-endian TIFF header "II" + 42 + IFD0 offset
  bytes[0] = 0x49;
  bytes[1] = 0x49;
  bd.setUint16(2, 42, Endian.little);
  bd.setUint32(4, ifdOffset, Endian.little);

  bd.setUint16(ifdOffset, entryCount, Endian.little);
  var pos = ifdOffset + 2;
  void writeTag(int tag, int type, int count, int value) {
    bd.setUint16(pos, tag, Endian.little);
    bd.setUint16(pos + 2, type, Endian.little);
    bd.setUint32(pos + 4, count, Endian.little);
    bd.setUint32(pos + 8, value, Endian.little);
    pos += 12;
  }

  writeTag(0x0100, 4, 1, w); // ImageWidth
  writeTag(0x0101, 4, 1, h); // ImageLength
  writeTag(0x0102, 3, 1, 16); // BitsPerSample
  writeTag(0x0103, 3, 1, 1); // Compression = Uncompressed
  writeTag(0x0106, 3, 1, 32803); // PhotometricInterpretation = CFA
  writeTag(0x0111, 4, 1, pixelOffset); // StripOffsets
  writeTag(0x0117, 4, 1, w * h * 2); // StripByteCounts
  bd.setUint32(pos, 0, Endian.little); // next IFD = 0

  for (var i = 0; i < w * h; i++) {
    bd.setUint16(pixelOffset + i * 2, 20000, Endian.big);
  }
  return bytes;
}
