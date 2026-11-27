import 'dart:async';

import 'package:camera_protocol/camera_protocol.dart';
import 'package:flutter/foundation.dart';

import '../../domain/models/app_models.dart';

/// Remote shutter cable controller supporting single, delayed, intervalometer, and burst modes.
class ShutterController extends ChangeNotifier {
  CameraSession? _session;

  ShutterTriggerMode _mode = ShutterTriggerMode.single;
  int _delaySeconds = 2;
  int _intervalSeconds = 5;
  int _totalShots = 10;
  int _videoDurationSeconds = 0; // 0 = manual stop
  bool _unlimitedShots = false;
  bool _afBeforeShot = true;

  bool _isRunning = false;
  bool _isRecordingVideo = false;
  int _shotsCaptured = 0;
  int _countdownSeconds = 0;
  int _videoElapsedSeconds = 0;
  Timer? _videoTimer;
  String _statusLabel = '就绪';
  String? _lastError;
  bool _cancelRequested = false;

  ShutterTriggerMode get mode => _mode;
  int get delaySeconds => _delaySeconds;
  int get intervalSeconds => _intervalSeconds;
  int get totalShots => _totalShots;
  int get videoDurationSeconds => _videoDurationSeconds;
  bool get unlimitedShots => _unlimitedShots;
  bool get afBeforeShot => _afBeforeShot;

  bool get isRunning => _isRunning;
  bool get isRecordingVideo => _isRecordingVideo;
  int get shotsCaptured => _shotsCaptured;
  int get countdownSeconds => _countdownSeconds;
  int get videoElapsedSeconds => _videoElapsedSeconds;
  String get statusLabel => _statusLabel;
  String? get lastError => _lastError;

  void attachSession(CameraSession? session) {
    _session = session;
    if (session == null && _isRunning) {
      stop();
    }
    notifyListeners();
  }

  void setMode(ShutterTriggerMode mode) {
    if (_isRunning) return;
    _mode = mode;
    notifyListeners();
  }

  void setDelaySeconds(int value) {
    _delaySeconds = value.clamp(0, 120);
    notifyListeners();
  }

  void setIntervalSeconds(int value) {
    _intervalSeconds = value.clamp(1, 3600);
    notifyListeners();
  }

  void setTotalShots(int value) {
    _totalShots = value.clamp(1, 9999);
    notifyListeners();
  }

  void setVideoDurationSeconds(int value) {
    _videoDurationSeconds = value.clamp(0, 1800);
    notifyListeners();
  }

  void setUnlimitedShots(bool value) {
    _unlimitedShots = value;
    notifyListeners();
  }

  void setAfBeforeShot(bool value) {
    _afBeforeShot = value;
    notifyListeners();
  }

  void applyPreset(ShutterPresetConfig preset) {
    if (_isRunning) return;
    _mode = preset.mode;
    _delaySeconds = preset.delaySeconds;
    _intervalSeconds = preset.intervalSeconds > 0 ? preset.intervalSeconds : 5;
    _totalShots = preset.shotCount > 0 ? preset.shotCount : 1;
    _unlimitedShots = preset.shotCount <= 0;
    notifyListeners();
  }

  Future<void> triggerHalfPressAf() async {
    final session = _session;
    if (session == null) return;
    _lastError = null;
    _statusLabel = '对焦中';
    notifyListeners();
    try {
      await session.triggerAutofocus();
      _statusLabel = '合焦完成';
    } on AutofocusFailedException {
      _lastError = '无法合焦，请调整对焦目标或光线';
      _statusLabel = '无法合焦';
    } catch (e) {
      _lastError = e.toString();
      _statusLabel = '无法合焦';
    }
    notifyListeners();
  }

  Future<void> start() async {
    final session = _session;
    if (session == null || _isRunning) return;

    _isRunning = true;
    _cancelRequested = false;
    _shotsCaptured = 0;
    _countdownSeconds = 0;
    _lastError = null;
    notifyListeners();

    try {
      switch (_mode) {
        case ShutterTriggerMode.single:
          await _fireSingle(session);
        case ShutterTriggerMode.delayed:
          await _runCountdown(_delaySeconds, labelPrefix: '延时倒计时');
          if (!_cancelRequested) {
            await _fireSingle(session);
          }
        case ShutterTriggerMode.interval:
          if (_delaySeconds > 0) {
            await _runCountdown(_delaySeconds, labelPrefix: '准备倒计时');
          }
          var shotIdx = 0;
          while (!_cancelRequested &&
              (_unlimitedShots || shotIdx < _totalShots)) {
            await _fireSingle(session);
            shotIdx++;
            if (_cancelRequested ||
                (!_unlimitedShots && shotIdx >= _totalShots)) {
              break;
            }
            await _runCountdown(_intervalSeconds, labelPrefix: '间隔等待');
          }
        case ShutterTriggerMode.burst:
          for (var i = 0; i < _totalShots && !_cancelRequested; i++) {
            await _fireSingle(session);
            if (i + 1 < _totalShots) {
              await Future<void>.delayed(const Duration(milliseconds: 200));
            }
          }
        case ShutterTriggerMode.video:
          await _runVideoCapture(session);
      }
      _statusLabel = _cancelRequested ? '已停止' : '拍摄完成';
    } on AutofocusFailedException {
      _lastError = '无法合焦，请调整构图或关闭拍前对焦';
      _statusLabel = '无法合焦';
    } catch (e) {
      _lastError = e.toString();
      _statusLabel = '拍摄中断';
    } finally {
      _videoTimer?.cancel();
      _isRecordingVideo = false;
      _isRunning = false;
      _countdownSeconds = 0;
      notifyListeners();
    }
  }

  void stop() {
    _cancelRequested = true;
    _statusLabel = '正在停止';
    notifyListeners();
  }

  Future<void> _runVideoCapture(CameraSession session) async {
    _statusLabel = '准备录像';
    notifyListeners();
    await session.startVideoRecording();
    _isRecordingVideo = true;
    _videoElapsedSeconds = 0;
    _statusLabel = '录像中';
    notifyListeners();

    final done = Completer<void>();
    _videoTimer?.cancel();
    _videoTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _videoElapsedSeconds++;
      if (_cancelRequested ||
          (_videoDurationSeconds > 0 &&
              _videoElapsedSeconds >= _videoDurationSeconds)) {
        timer.cancel();
        if (!done.isCompleted) done.complete();
      }
      notifyListeners();
    });

    while (!_cancelRequested && !done.isCompleted) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    _videoTimer?.cancel();
    await session.stopVideoRecording();
    _isRecordingVideo = false;
    _shotsCaptured++;
  }

  Future<void> _runCountdown(int seconds, {required String labelPrefix}) async {
    for (var s = seconds; s > 0 && !_cancelRequested; s--) {
      _countdownSeconds = s;
      _statusLabel = '$labelPrefix ${s}s';
      notifyListeners();
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    _countdownSeconds = 0;
  }

  Future<void> _fireSingle(CameraSession session) async {
    if (_cancelRequested) return;
    if (_afBeforeShot) {
      _statusLabel = '自动对焦';
      notifyListeners();
      try {
        await session.triggerAutofocus();
      } on AutofocusFailedException {
        rethrow;
      } catch (e) {
        // If body/lens is in MF mode (0x2005/0xA004), continue with shutter release.
        if (e is CameraProtocolException &&
            (e.code == 0x2005 || e.code == 0xA004)) {
          // Manual focus active on body/lens
        } else {
          rethrow;
        }
      }
    }
    if (_cancelRequested) return;
    _statusLabel = '释放快门';
    notifyListeners();
    await session.captureStill(saveToCard: true);
    _shotsCaptured++;
    notifyListeners();
  }

  @override
  void dispose() {
    _videoTimer?.cancel();
    super.dispose();
  }
}
