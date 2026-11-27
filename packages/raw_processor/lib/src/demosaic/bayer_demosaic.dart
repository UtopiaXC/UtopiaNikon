import 'dart:typed_data';

import '../models/raw_models.dart';

/// Bayer CFA demosaicing engine outputting linear RGB [Float32List] (R, G, B interleaved).
abstract final class BayerDemosaic {
  /// Converts [frame] into linear interleaved RGB floats in `[0.0, 1.0+]`
  /// with black-level subtraction already applied.
  static Float32List demosaic(
    DecodedBayerFrame frame, {
    DemosaicAlgorithm algorithm = DemosaicAlgorithm.malvarHeCutler,
  }) {
    final w = frame.width;
    final h = frame.height;
    final norm = Float32List(w * h);
    final black = frame.blackLevel.toDouble();
    final span = (frame.whiteLevel - frame.blackLevel).clamp(1, 65535).toDouble();

    for (var i = 0; i < w * h; i++) {
      final v = (frame.pixels[i] - black) / span;
      norm[i] = v < 0.0 ? 0.0 : v;
    }

    return switch (algorithm) {
      DemosaicAlgorithm.bilinear => _bilinear(norm, w, h, frame.cfaPattern),
      DemosaicAlgorithm.malvarHeCutler => _malvarHeCutler(norm, w, h, frame.cfaPattern),
    };
  }

  /// Returns CFA channel index at (x, y): 0 = R, 1 = G, 2 = B.
  static int channelAt(int x, int y, BayerPattern pattern) {
    final oddX = x & 1;
    final oddY = y & 1;
    return switch (pattern) {
      BayerPattern.rggb => (oddY == 0) ? (oddX == 0 ? 0 : 1) : (oddX == 0 ? 1 : 2),
      BayerPattern.bggr => (oddY == 0) ? (oddX == 0 ? 2 : 1) : (oddX == 0 ? 1 : 0),
      BayerPattern.grbg => (oddY == 0) ? (oddX == 0 ? 1 : 0) : (oddX == 0 ? 2 : 1),
      BayerPattern.gbrg => (oddY == 0) ? (oddX == 0 ? 1 : 2) : (oddX == 0 ? 0 : 1),
    };
  }

  static double _at(Float32List buf, int x, int y, int w, int h) {
    final cx = x < 0 ? -x : (x >= w ? 2 * w - 2 - x : x);
    final cy = y < 0 ? -y : (y >= h ? 2 * h - 2 - y : y);
    return buf[cy.clamp(0, h - 1) * w + cx.clamp(0, w - 1)];
  }

  static Float32List _bilinear(Float32List bayer, int w, int h, BayerPattern pattern) {
    final rgb = Float32List(w * h * 3);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final ch = channelAt(x, y, pattern);
        final c = _at(bayer, x, y, w, h);
        double r, g, b;

        if (ch == 0) {
          // Red pixel
          r = c;
          g = 0.25 * (_at(bayer, x - 1, y, w, h) + _at(bayer, x + 1, y, w, h) +
              _at(bayer, x, y - 1, w, h) + _at(bayer, x, y + 1, w, h));
          b = 0.25 * (_at(bayer, x - 1, y - 1, w, h) + _at(bayer, x + 1, y - 1, w, h) +
              _at(bayer, x - 1, y + 1, w, h) + _at(bayer, x + 1, y + 1, w, h));
        } else if (ch == 2) {
          // Blue pixel
          b = c;
          g = 0.25 * (_at(bayer, x - 1, y, w, h) + _at(bayer, x + 1, y, w, h) +
              _at(bayer, x, y - 1, w, h) + _at(bayer, x, y + 1, w, h));
          r = 0.25 * (_at(bayer, x - 1, y - 1, w, h) + _at(bayer, x + 1, y - 1, w, h) +
              _at(bayer, x - 1, y + 1, w, h) + _at(bayer, x + 1, y + 1, w, h));
        } else {
          // Green pixel: determine whether row is R-G or G-B
          g = c;
          final rowCh = channelAt(x + 1, y, pattern);
          if (rowCh == 0) {
            r = 0.5 * (_at(bayer, x - 1, y, w, h) + _at(bayer, x + 1, y, w, h));
            b = 0.5 * (_at(bayer, x, y - 1, w, h) + _at(bayer, x, y + 1, w, h));
          } else {
            b = 0.5 * (_at(bayer, x - 1, y, w, h) + _at(bayer, x + 1, y, w, h));
            r = 0.5 * (_at(bayer, x, y - 1, w, h) + _at(bayer, x, y + 1, w, h));
          }
        }

        final idx = (y * w + x) * 3;
        rgb[idx] = r;
        rgb[idx + 1] = g;
        rgb[idx + 2] = b;
      }
    }
    return rgb;
  }

  /// Malvar-He-Cutler (2004) 5x5 gradient-corrected linear Bayer interpolation.
  static Float32List _malvarHeCutler(
    Float32List bayer,
    int w,
    int h,
    BayerPattern pattern,
  ) {
    final rgb = Float32List(w * h * 3);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final ch = channelAt(x, y, pattern);
        final c = _at(bayer, x, y, w, h);

        final n1 = _at(bayer, x, y - 1, w, h);
        final s1 = _at(bayer, x, y + 1, w, h);
        final w1 = _at(bayer, x - 1, y, w, h);
        final e1 = _at(bayer, x + 1, y, w, h);

        final n2 = _at(bayer, x, y - 2, w, h);
        final s2 = _at(bayer, x, y + 2, w, h);
        final w2 = _at(bayer, x - 2, y, w, h);
        final e2 = _at(bayer, x + 2, y, w, h);

        final nw = _at(bayer, x - 1, y - 1, w, h);
        final ne = _at(bayer, x + 1, y - 1, w, h);
        final sw = _at(bayer, x - 1, y + 1, w, h);
        final se = _at(bayer, x + 1, y + 1, w, h);

        double r, g, b;
        if (ch == 0) {
          // Red center
          r = c;
          g = (4.0 * c + 2.0 * (n1 + s1 + w1 + e1) - (n2 + s2 + w2 + e2)) / 8.0;
          b = (6.0 * c + 2.0 * (nw + ne + sw + se) - 1.5 * (n2 + s2 + w2 + e2)) / 8.0;
        } else if (ch == 2) {
          // Blue center
          b = c;
          g = (4.0 * c + 2.0 * (n1 + s1 + w1 + e1) - (n2 + s2 + w2 + e2)) / 8.0;
          r = (6.0 * c + 2.0 * (nw + ne + sw + se) - 1.5 * (n2 + s2 + w2 + e2)) / 8.0;
        } else {
          // Green center
          g = c;
          final rowCh = channelAt(x + 1, y, pattern);
          final horiz = (5.0 * c + 4.0 * (w1 + e1) - (w2 + e2 + nw + ne + sw + se) + 0.5 * (n2 + s2)) / 8.0;
          final vert = (5.0 * c + 4.0 * (n1 + s1) - (n2 + s2 + nw + ne + sw + se) + 0.5 * (w2 + e2)) / 8.0;
          if (rowCh == 0) {
            r = horiz;
            b = vert;
          } else {
            b = horiz;
            r = vert;
          }
        }

        final idx = (y * w + x) * 3;
        rgb[idx] = r < 0.0 ? 0.0 : r;
        rgb[idx + 1] = g < 0.0 ? 0.0 : g;
        rgb[idx + 2] = b < 0.0 ? 0.0 : b;
      }
    }
    return rgb;
  }
}
