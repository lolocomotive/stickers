import 'dart:math';

import 'package:flutter/material.dart' show RangeValues;
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';

/// WhatsApp rejects animated stickers that last longer.
const Duration maxStickerDuration = Duration(milliseconds: WhatsappStickerLimits.maxAnimationDuration);

/// The largest fraction of a clip lasting [duration] that fits in a sticker
/// when played at [speed].
double maxTrimSpan(Duration duration, double speed) {
  if (duration <= Duration.zero) return 1;
  return min(1, maxStickerDuration.inMicroseconds * speed / duration.inMicroseconds);
}

/// Shrinks [range] to [maxSpan]. The start is kept, unless [keepEnd] is set.
RangeValues limitTrimRange(RangeValues range, double maxSpan, {bool keepEnd = false}) {
  if (range.end - range.start <= maxSpan) return range;
  return keepEnd ? RangeValues(range.end - maxSpan, range.end) : RangeValues(range.start, range.start + maxSpan);
}
