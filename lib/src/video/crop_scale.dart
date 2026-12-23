import 'dart:async';

import 'package:flutter/services.dart';

import 'common.dart';

class CropAndScaleService {
  static const _methodChannel = MethodChannel('de.loicezt.stickers/methods');

  // Shared, as a stream that is no longer listened to also stops the others of the same channel.
  static final _events = const EventChannel('de.loicezt.stickers/progress_trim').receiveBroadcastStream();

  // A stream controller to expose a single, unified progress stream
  final _progressController = StreamController<Progress>.broadcast();

  Stream<Progress> get progressStream => _progressController.stream;

  late final StreamSubscription<dynamic> _subscription;

  CropAndScaleService() {
    // Listen to the native event channel as soon as the service is created
    _subscription = _events.listen(_onProgress, onError: _onError);
  }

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
    print("Error on EventChannel: $error");
    _progressController.add(Progress(status: Status.FAILED));
  }

  Future<void> start({
    required String inputFile,
    required String outputFile,
    required Duration start,
    required Duration end,
    double speed = 1.0,
    double cropLeft = 0.0,
    double cropTop = 0.0,
    double cropRight = 1.0,
    double cropBottom = 1.0,
    int rotation = 0,
    bool stretch = false,
  }) async {
    try {
      await _methodChannel.invokeMethod('startTrim', {
        'inputFile': inputFile,
        'outputFile': outputFile,
        'startTimeUs': start.inMicroseconds.toString(),
        'endTimeUs': end.inMicroseconds.toString(),
        'speed': speed,
        'cropLeft': cropLeft,
        'cropTop': cropTop,
        'cropRight': cropRight,
        'cropBottom': cropBottom,
        'rotation': rotation,
        'stretch': stretch,
      });
    } on PlatformException catch (e) {
      print("Failed to start transcoding: '${e.message}'.");
    }
  }

  Future<void> cancel() async {
    try {
      await _methodChannel.invokeMethod('cancelTrim');
    } on PlatformException catch (e) {
      print("Failed to cancel transcoding: '${e.message}'.");
    }
  }

  void dispose() {
    _subscription.cancel();
    _progressController.close();
  }
}
