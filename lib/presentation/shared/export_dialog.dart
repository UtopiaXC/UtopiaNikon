import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:raw_processor/raw_processor.dart';

import '../../core/services/app_controller.dart';
import '../../domain/models/app_models.dart';
import '../theme/studio_theme.dart';

/// Clean export configuration modal returning an [ExportTargetConfig] if confirmed.
Future<ExportTargetConfig?> showExportConfigDialog(
  BuildContext context, {
  required AppController controller,
  required bool includesRaw,
  required int itemCount,
}) {
  return showDialog<ExportTargetConfig>(
    context: context,
    builder: (ctx) => _ExportConfigDialog(
      controller: controller,
      includesRaw: includesRaw,
      itemCount: itemCount,
    ),
  );
}

class _ExportConfigDialog extends StatefulWidget {
  const _ExportConfigDialog({
    required this.controller,
    required this.includesRaw,
    required this.itemCount,
  });

  final AppController controller;
  final bool includesRaw;
  final int itemCount;

  @override
  State<_ExportConfigDialog> createState() => _ExportConfigDialogState();
}

class _ExportConfigDialogState extends State<_ExportConfigDialog> {
  late ExportDestinationType _dest;
  late String _customDir;
  late bool _renderRaw;
  late DemosaicAlgorithm _demosaic;
  late RawOutputFormat _outputFormat;
  late WhiteBalancePreset _wb;

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    _dest = c.exportDestination;
    _customDir = c.customExportDir;
    _renderRaw = c.renderRawOnExport;
    _demosaic = c.demosaicAlgorithm;
    _outputFormat = c.rawOutputFormat;
    _wb = c.rawWhiteBalance;
  }

  Future<void> _pickFolder() async {
    final selected = await FilePicker.platform.getDirectoryPath();
    if (selected != null && selected.isNotEmpty) {
      setState(() {
        _customDir = selected;
        _dest = ExportDestinationType.customFolder;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.download_rounded, color: StudioColors.accent, size: 22),
          const SizedBox(width: 8),
          Text('导出 ${widget.itemCount} 项'),
        ],
      ),
      content: SizedBox(
        width: 390,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '保存位置',
                style: TextStyle(fontSize: 12, color: StudioColors.textSecondary),
              ),
              const SizedBox(height: 8),
              SegmentedButton<ExportDestinationType>(
                segments: const [
                  ButtonSegment(
                    value: ExportDestinationType.systemGallery,
                    icon: Icon(Icons.photo_library_outlined, size: 16),
                    label: Text('系统相册'),
                  ),
                  ButtonSegment(
                    value: ExportDestinationType.customFolder,
                    icon: Icon(Icons.folder_open_rounded, size: 16),
                    label: Text('指定目录'),
                  ),
                ],
                selected: {_dest},
                onSelectionChanged: (s) {
                  setState(() => _dest = s.first);
                },
              ),
              if (_dest == ExportDestinationType.customFolder) ...[
                const SizedBox(height: 10),
                InkWell(
                  onTap: _pickFolder,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: StudioColors.card,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: StudioColors.border),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.folder_rounded,
                          size: 18,
                          color: StudioColors.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _customDir.isEmpty ? '点击选择目录' : _customDir,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (widget.includesRaw) ...[
                const SizedBox(height: 18),
                const Divider(),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text(
                      'RAW解算',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Tooltip(
                      message:
                          '开启后将对 NEF 原始传感器数据执行 RAW解算并输出可直接查看的渲染图片；关闭则保留原格式 NEF 文件。',
                      child: Icon(
                        Icons.help_outline_rounded,
                        size: 16,
                        color: StudioColors.textMuted,
                      ),
                    ),
                    const Spacer(),
                    Switch(
                      value: _renderRaw,
                      onChanged: (v) => setState(() => _renderRaw = v),
                    ),
                  ],
                ),
                if (_renderRaw) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Text(
                        '算法',
                        style: TextStyle(
                          fontSize: 12,
                          color: StudioColors.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Tooltip(
                        message:
                            '梯度校正边缘更锐利且噪点更低；双线性速度更快。',
                        child: Icon(
                          Icons.help_outline_rounded,
                          size: 14,
                          color: StudioColors.textMuted,
                        ),
                      ),
                      const Spacer(),
                      DropdownButton<DemosaicAlgorithm>(
                        value: _demosaic,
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
                          if (v != null) setState(() => _demosaic = v);
                        },
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      const Text(
                        '白平衡',
                        style: TextStyle(
                          fontSize: 12,
                          color: StudioColors.textSecondary,
                        ),
                      ),
                      const Spacer(),
                      DropdownButton<WhiteBalancePreset>(
                        value: _wb,
                        underline: const SizedBox.shrink(),
                        items: const [
                          DropdownMenuItem(
                            value: WhiteBalancePreset.asShot,
                            child: Text('机内预设'),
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
                          if (v != null) setState(() => _wb = v);
                        },
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      const Text(
                        '输出格式',
                        style: TextStyle(
                          fontSize: 12,
                          color: StudioColors.textSecondary,
                        ),
                      ),
                      const Spacer(),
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
                    ],
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () async {
            if (_dest == ExportDestinationType.customFolder &&
                _customDir.trim().isEmpty) {
              await _pickFolder();
              if (_customDir.trim().isEmpty) return;
            }
            await widget.controller.setExportConfig(
              destination: _dest,
              customDir: _customDir,
              renderRaw: _renderRaw,
              demosaicAlgorithm: _demosaic,
              rawOutputFormat: _outputFormat,
              rawWhiteBalance: _wb,
            );
            if (!context.mounted) return;
            Navigator.of(context).pop(
              ExportTargetConfig(
                destinationType: _dest,
                directoryPath: _customDir,
                renderRaw: _renderRaw,
                demosaicAlgorithm: _demosaic,
                outputFormat: _outputFormat,
                whiteBalance: _wb,
              ),
            );
          },
          child: const Text('开始导出'),
        ),
      ],
    );
  }
}
