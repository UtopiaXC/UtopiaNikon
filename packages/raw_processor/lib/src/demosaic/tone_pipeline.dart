import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models/raw_models.dart';

/// Tone-maps linear demosaiced RGB data into display-ready sRGB JPEG/PNG/TIFF bytes.
abstract final class TonePipeline {
  static Uint8List renderAndEncode({
    required Float32List linearRgb,
    required int width,
    required int height,
    required List<double> asShotWb,
    required RawRenderOptions options,
  }) {
    final wb = _resolveWbGains(linearRgb, width * height, asShotWb, options.whiteBalance);
    // Apply ~+0.85 EV Nikon raw-to-JPEG headroom compensation with highlight roll-off.
    final expScale = pow(2.0, options.exposureEv + 0.85).toDouble();
    final contrast = options.contrast;
    final saturation = options.saturation;

    final outImg = img.Image(width: width, height: height, numChannels: 3);

    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final idx = (y * width + x) * 3;
        var r = linearRgb[idx] * wb[0] * expScale;
        var g = linearRgb[idx + 1] * wb[1] * expScale;
        var b = linearRgb[idx + 2] * wb[2] * expScale;

        // Subtle Nikon-like DSLR sRGB color matrix refinement in linear space
        final mr = 1.18 * r - 0.14 * g - 0.04 * b;
        final mg = -0.06 * r + 1.12 * g - 0.06 * b;
        final mb = -0.02 * r - 0.14 * g + 1.16 * b;

        // Smooth highlight shoulder roll-off above 0.75 to preserve sky/bright details
        r = _rollOffHighlight(mr < 0.0 ? 0.0 : mr);
        g = _rollOffHighlight(mg < 0.0 ? 0.0 : mg);
        b = _rollOffHighlight(mb < 0.0 ? 0.0 : mb);

        // Saturation adjustment
        final lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        r = (lum + (r - lum) * saturation).clamp(0.0, 1.0);
        g = (lum + (g - lum) * saturation).clamp(0.0, 1.0);
        b = (lum + (b - lum) * saturation).clamp(0.0, 1.0);

        // sRGB OETF gamma + gentle contrast S-curve
        final sr = _applyCurve(_linearToSrgb(r), contrast);
        final sg = _applyCurve(_linearToSrgb(g), contrast);
        final sb = _applyCurve(_linearToSrgb(b), contrast);

        outImg.setPixelRgb(
          x,
          y,
          (sr * 255.0).round().clamp(0, 255),
          (sg * 255.0).round().clamp(0, 255),
          (sb * 255.0).round().clamp(0, 255),
        );
      }
    }

    return switch (options.outputFormat) {
      RawOutputFormat.jpeg => Uint8List.fromList(
          img.encodeJpg(outImg, quality: options.jpegQuality.clamp(50, 100)),
        ),
      RawOutputFormat.png => Uint8List.fromList(img.encodePng(outImg)),
      RawOutputFormat.tiff => Uint8List.fromList(img.encodeTiff(outImg)),
    };
  }

  static List<double> _resolveWbGains(
    Float32List rgb,
    int pixelCount,
    List<double> asShotWb,
    WhiteBalancePreset preset,
  ) {
    switch (preset) {
      case WhiteBalancePreset.asShot:
        final r = asShotWb.isNotEmpty ? asShotWb[0] : 1.95;
        final g = asShotWb.length > 1 ? asShotWb[1] : 1.0;
        final b = asShotWb.length > 3 ? asShotWb[3] : 1.35;
        return [r, g, b];
      case WhiteBalancePreset.daylight:
        return [1.98, 1.0, 1.38];
      case WhiteBalancePreset.cloudy:
        return [2.18, 1.0, 1.24];
      case WhiteBalancePreset.tungsten:
        return [1.36, 1.0, 2.25];
      case WhiteBalancePreset.auto:
        // Gray-world white balance estimation sampling every 4th pixel for speed.
        var sumR = 0.0;
        var sumG = 0.0;
        var sumB = 0.0;
        var samples = 0;
        for (var i = 0; i < pixelCount; i += 4) {
          final idx = i * 3;
          final r = rgb[idx];
          final g = rgb[idx + 1];
          final b = rgb[idx + 2];
          if (g > 0.01 && g < 0.95) {
            sumR += r;
            sumG += g;
            sumB += b;
            samples++;
          }
        }
        if (samples == 0 || sumR <= 0 || sumB <= 0) {
          return [1.95, 1.0, 1.35];
        }
        final avgR = sumR / samples;
        final avgG = sumG / samples;
        final avgB = sumB / samples;
        return [
          (avgG / avgR).clamp(0.6, 3.5),
          1.0,
          (avgG / avgB).clamp(0.6, 3.5),
        ];
    }
  }

  static double _rollOffHighlight(double v) {
    if (v <= 0.75) return v;
    final excess = v - 0.75;
    return (0.75 + 0.25 * (excess / (excess + 0.25))).clamp(0.0, 1.0);
  }

  static double _linearToSrgb(double c) {
    if (c <= 0.0031308) return 12.92 * c;
    return 1.055 * pow(c, 1.0 / 2.4) - 0.055;
  }

  static double _applyCurve(double v, double contrast) {
    if ((contrast - 1.0).abs() < 0.001) return v;
    final centered = (v - 0.5) * contrast + 0.5;
    return centered.clamp(0.0, 1.0);
  }
}
