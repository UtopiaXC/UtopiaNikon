import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:raw_processor/raw_processor.dart';

import '../../domain/models/app_models.dart';

/// Handles finalization of downloaded camera files:
/// optional RAW demosaic rendering in an Isolate, then exporting to System Gallery or folder.
class ExportStorageService {
  Future<String> finalizeDownloadedFile({
    required File downloadedTempFile,
    required String originalFilename,
    required bool isRaw,
    required ExportTargetConfig target,
  }) async {
    File sourceToSave = downloadedTempFile;
    String outputFilename = originalFilename;
    File? renderedTempFile;

    try {
      if (isRaw && target.renderRaw) {
        final rawBytes = await downloadedTempFile.readAsBytes();
        final options = RawRenderOptions(
          demosaicAlgorithm: target.demosaicAlgorithm,
          whiteBalance: target.whiteBalance,
          exposureEv: target.exposureEv,
          outputFormat: target.outputFormat,
        );

        final rendered = await Isolate.run(
          () => RawProcessor.renderNef(rawBytes, options: options),
        );

        final ext = switch (target.outputFormat) {
          RawOutputFormat.jpeg => 'jpg',
          RawOutputFormat.png => 'png',
          RawOutputFormat.tiff => 'tif',
        };
        final baseName = p.basenameWithoutExtension(originalFilename);
        outputFilename = '${baseName}_rendered.$ext';
        renderedTempFile = File('${downloadedTempFile.path}.rendered.$ext');
        await renderedTempFile.writeAsBytes(rendered.encodedBytes, flush: true);
        sourceToSave = renderedTempFile;
      }

      if (target.destinationType == ExportDestinationType.customFolder &&
          target.directoryPath.trim().isNotEmpty) {
        final destDir = Directory(target.directoryPath);
        await destDir.create(recursive: true);
        final destFile = _uniqueFile(destDir.path, outputFilename);
        await sourceToSave.copy(destFile.path);
        return destFile.path;
      }

      // System Gallery destination
      if (Platform.isAndroid || Platform.isIOS) {
        final ext = p.extension(outputFilename).toLowerCase();
        final canSaveToPhotos = ext == '.jpg' || ext == '.jpeg' || ext == '.png';
        if (canSaveToPhotos) {
          await Gal.putImage(sourceToSave.path, album: 'UtopiaNikon');
          return 'Photos/UtopiaNikon/$outputFilename';
        }
        // Raw NEF files on mobile cannot always enter system photo roll; place in Documents/UtopiaNikon.
        final docs = await getApplicationDocumentsDirectory();
        final exportDir = Directory(p.join(docs.path, 'UtopiaNikon'));
        await exportDir.create(recursive: true);
        final dest = _uniqueFile(exportDir.path, outputFilename);
        await sourceToSave.copy(dest.path);
        return dest.path;
      }

      // Desktop system gallery equivalent: user Pictures/UtopiaNikon
      final desktopGallery = await _desktopPicturesDir();
      await desktopGallery.create(recursive: true);
      final destFile = _uniqueFile(desktopGallery.path, outputFilename);
      await sourceToSave.copy(destFile.path);
      return destFile.path;
    } finally {
      if (renderedTempFile != null && await renderedTempFile.exists()) {
        try {
          await renderedTempFile.delete();
        } catch (_) {}
      }
    }
  }

  /// Renders a RAW NEF buffer in a background Isolate for in-app preview or export.
  Future<RawRenderResult> renderPreviewInIsolate(
    Uint8List nefBytes, {
    RawRenderOptions options = const RawRenderOptions(),
  }) {
    return Isolate.run(() => RawProcessor.renderNef(nefBytes, options: options));
  }

  Future<Directory> _desktopPicturesDir() async {
    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        (await getApplicationDocumentsDirectory()).path;
    return Directory(p.join(home, 'Pictures', 'UtopiaNikon'));
  }

  File _uniqueFile(String dirPath, String filename) {
    final base = p.basenameWithoutExtension(filename);
    final ext = p.extension(filename);
    var candidate = File(p.join(dirPath, filename));
    var index = 1;
    while (candidate.existsSync()) {
      candidate = File(p.join(dirPath, '${base}_$index$ext'));
      index++;
    }
    return candidate;
  }
}
