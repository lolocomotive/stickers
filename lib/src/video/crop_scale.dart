import 'package:stickers/src/telemetry/telemetry.dart';
import 'dart:async';
import 'package:flutter/services.dart';

import 'common.dart';


class CropAndScaleService {
  static const _methodChannel = MethodChannel('de.loicezt.stickers/methods');
  static const _eventChannel = EventChannel('de.loicezt.stickers/progress_trim');

  // A stream controller to expose a single, unified progress stream
  final _progressController = StreamController<Progress>.broadcast();
  Stream<Progress> get progressStream => _progressController.stream;

  CropAndScaleService() {
    // Listen to the native event channel as soon as the service is created
    _subscription = _eventChannel.receiveBroadcastStream().listen(_onProgress, onError: _onError);
  }

  late final StreamSubscription<dynamic> _subscription;

  void _onProgress(dynamic data) {
    if (data is Map) {
      final statusString = data['status'] as String?;
      final status = Status.values.firstWhere(
            (e) => e.toString() == 'Status.$statusString',
        orElse: () => Status.IDLE,
      );

      final progress = Progress(
        status: status,
        progress: (data['progress'] as num?)?.toDouble() ?? 0.0,
        currentFrame: data['currentFrame'] as int? ?? 0,
        totalFrames: data['totalFrames'] as int? ?? 0,
      );
      _progressController.add(progress);
    }
  }

  void _onError(Object error) {
    Telemetry.error('VideoTrim', 'Error en el canal de progreso', error);
    _progressController.add(Progress(status: Status.FAILED));
  }

  /// Returns false if the native side refused to start (nothing will be reported on the stream then).
  Future<bool> start({
    required String inputFile,
    required String outputFile,
    required Duration start,
    required Duration end,
  }) async {
    try {
      await _methodChannel.invokeMethod('startTrim', {
        'inputFile': inputFile,
        'outputFile': outputFile,
        'startTimeUs': start.inMicroseconds.toString(),
        'endTimeUs': end.inMicroseconds.toString(),
      });
      return true;
    } on PlatformException catch (e, st) {
      Telemetry.error('VideoTrim', 'No se pudo iniciar el recorte', e, st);
      return false;
    }
  }

  Future<void> cancel() async {
    try {
      await _methodChannel.invokeMethod('cancelTrim');
    } on PlatformException catch (e, st) {
      Telemetry.warn('VideoTrim', 'No se pudo cancelar el recorte', e, st);
    }
  }

  void dispose() {
    _subscription.cancel();
    _progressController.close();
  }
}
