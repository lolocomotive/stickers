import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/dialogs/app_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/sound/recording_latency.dart';
import 'package:stickers/src/sound/sound_service.dart';

/// Lets the user set the latency of recordings, or measure it.
class RecordingLatencyDialog extends StatefulWidget {
  const RecordingLatencyDialog({super.key});

  @override
  State<RecordingLatencyDialog> createState() => _RecordingLatencyDialogState();
}

class _RecordingLatencyDialogState extends State<RecordingLatencyDialog> {
  bool _isMeasuring = false;

  /// Why it couldn't be measured.
  String? _error;

  Future<void> _measure() async {
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      _isMeasuring = true;
      _error = null;
    });
    int? latency;
    String? error;
    try {
      if (await SoundService.requestMicrophone()) {
        latency = await RecordingLatency.measure();
        if (latency == null) error = l10n.latencyNotMeasured;
      } else {
        error = l10n.microphoneDenied;
      }
    } catch (e) {
      debugPrint("Couldn't measure the latency: $e");
      error = l10n.latencyNotMeasured;
    }
    if (!mounted) return;
    if (latency != null) settings.recordingLatency.value = latency;
    setState(() {
      _isMeasuring = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hintStyle = theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant);
    return AppDialog(
      title: Text(l10n.recordingLatency),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.recordingLatencyDescription, style: hintStyle),
          const SizedBox(height: 24),
          ValueListenableBuilder(
            valueListenable: settings.recordingLatency,
            builder: (context, latency, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text("$latency ms", textAlign: TextAlign.center, style: theme.textTheme.headlineMedium),
                Slider(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  min: RecordingLatency.min.toDouble(),
                  max: RecordingLatency.max.toDouble(),
                  value: latency.clamp(RecordingLatency.min, RecordingLatency.max).toDouble(),
                  onChanged: _isMeasuring
                      ? null
                      : (value) => settings.recordingLatency.value = (value / 5).round() * 5,
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: _isMeasuring ? null : _measure,
            icon: _isMeasuring
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.hearing),
            label: Text(_isMeasuring ? l10n.measuringLatency : l10n.measureLatency),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                _error == null ? Icons.headset_off : Icons.error_outline,
                size: 20,
                color: _error == null ? colors.onSurfaceVariant : colors.error,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _error ?? l10n.measureLatencyWarning,
                  style: _error == null ? hintStyle : hintStyle?.copyWith(color: colors.error),
                ),
              ),
            ],
          ),
        ],
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.done))],
    );
  }
}
