import 'package:camera_protocol/camera_protocol.dart';
import 'package:flutter/material.dart';
import 'package:raw_processor/raw_processor.dart';

import '../../core/services/app_controller.dart';
import '../../domain/models/app_models.dart';
import '../theme/studio_theme.dart';

/// Interactive RAW demosaic previewer that downloads the NEF, runs Bayer demosaicing
/// in an Isolate, and lets the user adjust parameters before exporting.
Future<void> showRawDemosaicPreviewDialog(
  BuildContext context, {
  required AppController controller,
  required CameraMediaObject mediaObject,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _RawPreviewDialog(
      controller: controller,
      mediaObject: mediaObject,
    ),
  );
}

class _RawPreviewDialog extends StatefulWidget {
  const _RawPreviewDialog({
    required this.controller,
    required this.mediaObject,
  });

  final AppController controller;
  final CameraMediaObject mediaObject;

  @override
  State<_RawPreviewDialog> createState() => _RawPreviewDialogState();
}

class _RawPreviewDialogState extends State<_RawPreviewDialog> {
  DemosaicAlgorithm _algorithm = DemosaicAlgorithm.malvarHeCutler;
  WhiteBalancePreset _wb = WhiteBalancePreset.asShot;
  double _ev = 0.0;
  RawOutputFormat _outputFormat = RawOutputFormat.jpeg;

  bool _loading = true;
  String? _error;
  RawRenderResult? _result;

  @override
  void initState() {
    super.initState();
    _algorithm = widget.controller.demosaicAlgorithm;
    _wb = widget.controller.rawWhiteBalance;
    _outputFormat = widget.controller.rawOutputFormat;
    _runRender();
  }

  Future<void> _runRender() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.controller.previewDemosaicedRaw(
        widget.mediaObject,
        options: RawRenderOptions(
          demosaicAlgorithm: _algorithm,
          whiteBalance: _wb,
          exposureEv: _ev,
          outputFormat: RawOutputFormat.jpeg,
        ),
      );
      if (!mounted) return;
      setState(() {
        _result = res;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final dialogWidth = (size.width * 0.85).clamp(320.0, 960.0);
    final dialogHeight = (size.height * 0.82).clamp(400.0, 680.0);

    return Dialog(
      child: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 12, 12),
              child: Row(
                children: [
                  const Icon(Icons.auto_fix_high_rounded, color: StudioColors.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.mediaObject.filename,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (_result != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        '${_result!.width}x${_result!.height}  ${_result!.elapsedMs}ms',
                        style: const TextStyle(
                          fontSize: 12,
                          color: StudioColors.textSecondary,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: Container(
                color: StudioColors.canvas,
                alignment: Alignment.center,
                child: _loading
                    ? const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 12),
                          Text(
                            '正在RAW解算',
                            style: TextStyle(color: StudioColors.textSecondary),
                          ),
                        ],
                      )
                    : (_error != null
                        ? Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              _error!,
                              style: const TextStyle(color: StudioColors.danger),
                            ),
                          )
                        : (_result == null
                            ? const SizedBox.shrink()
                            : InteractiveViewer(
                                maxScale: 6.0,
                                child: Image.memory(
                                  _result!.encodedBytes,
                                  fit: BoxFit.contain,
                                ),
                              ))),
              ),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(
                spacing: 16,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DropdownButton<DemosaicAlgorithm>(
                    value: _algorithm,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(
                        value: DemosaicAlgorithm.malvarHeCutler,
                        child: Text('梯度校正'),
                      ),
                      DropdownMenuItem(
                        value: DemosaicAlgorithm.bilinear,
                        child: Text('双线性'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => _algorithm = v);
                        _runRender();
                      }
                    },
                  ),
                  DropdownButton<WhiteBalancePreset>(
                    value: _wb,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(
                        value: WhiteBalancePreset.asShot,
                        child: Text('机内白平衡'),
                      ),
                      DropdownMenuItem(
                        value: WhiteBalancePreset.auto,
                        child: Text('自动灰平衡'),
                      ),
                      DropdownMenuItem(
                        value: WhiteBalancePreset.daylight,
                        child: Text('日光'),
                      ),
                      DropdownMenuItem(
                        value: WhiteBalancePreset.cloudy,
                        child: Text('阴天'),
                      ),
                      DropdownMenuItem(
                        value: WhiteBalancePreset.tungsten,
                        child: Text('钨丝灯'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => _wb = v);
                        _runRender();
                      }
                    },
                  ),
                  SizedBox(
                    width: 170,
                    child: Row(
                      children: [
                        const Text(
                          '曝光',
                          style: TextStyle(
                            fontSize: 12,
                            color: StudioColors.textSecondary,
                          ),
                        ),
                        Expanded(
                          child: Slider(
                            value: _ev,
                            min: -2.0,
                            max: 2.0,
                            divisions: 8,
                            label: '${_ev >= 0 ? '+' : ''}${_ev.toStringAsFixed(1)}',
                            onChanged: (v) => setState(() => _ev = v),
                            onChangeEnd: (_) => _runRender(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  DropdownButton<RawOutputFormat>(
                    value: _outputFormat,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(
                        value: RawOutputFormat.jpeg,
                        child: Text('JPEG'),
                      ),
                      DropdownMenuItem(
                        value: RawOutputFormat.png,
                        child: Text('PNG'),
                      ),
                      DropdownMenuItem(
                        value: RawOutputFormat.tiff,
                        child: Text('TIFF'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _outputFormat = v);
                    },
                  ),
                  FilledButton.icon(
                    onPressed: _loading
                        ? null
                        : () async {
                            await widget.controller.exportSingle(
                              widget.mediaObject,
                              overrideTarget: ExportTargetConfig(
                                destinationType:
                                    widget.controller.exportDestination,
                                directoryPath:
                                    widget.controller.customExportDir,
                                renderRaw: true,
                                demosaicAlgorithm: _algorithm,
                                outputFormat: _outputFormat,
                                whiteBalance: _wb,
                                exposureEv: _ev,
                              ),
                            );
                            if (context.mounted) {
                              Navigator.of(context).pop();
                            }
                          },
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: const Text('导出渲染图'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
