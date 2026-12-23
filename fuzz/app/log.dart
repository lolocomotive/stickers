// What is written to the log of Android, where fuzz/run.dart reads it.

import 'dart:io';

import 'package:flutter/foundation.dart';

/// Must be the same in fuzz/run.dart.
const _prefix = "FUZZ";

void log(String message) => _print("$_prefix $message");

/// Not debugPrint, which delays messages that would be lost in a crash.
// ignore: avoid_print
void _print(String line) => print(line.length > 900 ? "${line.substring(0, 900)}..." : line);

/// Whether the app asked to be restarted, which run.dart does. Nothing that happens until then matters.
bool isRestarting = false;

/// Reports all errors nothing handled.
void catchErrors() {
  FlutterError.onError = (details) {
    final message = details.exceptionAsString();
    if (details.library == "image resource service" && _isDamagedImage(message)) return;
    // Deleted while it was being loaded. Images that are still shown handle it themselves.
    if (details.library == "image resource service" && details.exception is PathNotFoundException) return;
    // In NestedScrollView, when its content changes while it's being dragged. It does nothing in release builds.
    if (message.contains("'activity!.isScrolling'")) return;
    final level = details.library == "image resource service" ? "WARNING" : _levelOf(details.exception, message);
    _report(level, details.exception, details.stack, details.toString());
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    reportError(error, stack);
    return true;
  };
}

void reportError(Object error, StackTrace stack) => _report(_levelOf(error, "$error"), error, stack, "$error\n$stack");

/// The fuzzer damages images on purpose, and the framework reports it for each one that isn't shown.
bool _isDamagedImage(String message) =>
    message.contains("Invalid image data") ||
    message.contains("Could not decompress image") ||
    message.contains("Codec failed") ||
    message.contains("is empty and cannot be loaded as an image");

/// Assertions of Flutter only exist in debug builds, where errors in the layout cause many more of them. They are mistakes
/// in the app, but users don't notice most of them.
String _levelOf(Object error, String message) {
  if (error is! AssertionError && error is! FlutterError) return "ERROR";
  // Without assertions, these are other exceptions.
  return message.contains(RegExp("called after dispose|deactivated widget|does not include a")) ? "ERROR" : "WARNING";
}

final _reported = <String, int>{};

void _report(String level, Object error, StackTrace? stack, String details) {
  if (isRestarting) return;
  final location = _findLocation("${stack ?? ""}", details);
  final message = "$error".split("\n").firstWhere((line) => line.trim().isNotEmpty, orElse: () => "");
  // Assertions at the same place follow from each other.
  final summary = (error is AssertionError || error is FlutterError) && level == "WARNING" && location != null
      ? "Assertion in $location"
      : "${error.runtimeType} in ${location ?? "Flutter"}: ${_generalize(message)}";
  final count = _reported.update(summary, (count) => count + 1, ifAbsent: () => 1);
  // A broken widget can fail in every frame.
  if (count > 3) return;
  _print("$_prefix-$level $summary");
  if (count == 1) details.split("\n").take(80).forEach((line) => _print("$_prefix-DETAILS $line"));
  _print("$_prefix-END");
}

/// The place in the app that is the closest to the error.
String? _findLocation(String stack, String details) {
  final frame = RegExp(r"^#\d+\s+(.*) \((package:stickers/[^:)]+)", multiLine: true).firstMatch(stack);
  if (frame != null) return "${frame[1]} (${frame[2]})";
  // Flutter tells which widget it was.
  final widget = RegExp(r"error-causing widget was:\s+(\w+)[\s\S]*?/(lib/[^\s:]+:\d+)").firstMatch(details);
  return widget == null ? null : "${widget[1]} (${widget[2]})";
}

/// Leaves out what is different each time.
String _generalize(String message) {
  final general = message.replaceAll(RegExp(r"#[0-9a-f]{5}\b|/data/\S+|\d+"), "*");
  return general.length > 150 ? general.substring(0, 150) : general;
}
