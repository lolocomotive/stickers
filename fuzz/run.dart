// Uses the app at random on an emulator, and reports crashes, freezes and errors that nothing handled.
//
//     dart run fuzz/run.dart
//
// The app is built with fuzz/app/main.dart, which adds a monkey to it. All data of the app on the emulator is deleted.
// The report is written to build/fuzz.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

const _package = "de.loicezt.stickers";
const _deviceDir = "/data/local/tmp/fuzz";
const _apk = "build/app/outputs/flutter-apk/app-debug.apk";

const _usage = """
Usage: dart run fuzz/run.dart [options]
  --minutes=N   How long to run, 10 by default
  --session=N   Minutes until the app is started again, 3 by default
  --seed=N      Repeats the choices of a previous run
  --device=ID   An emulator, as listed by adb devices
  --no-build    Uses the last build
  --restart=CMD Starts the emulator again if it stops, which is tried as long as the app could be used in between
  --strict      Also fails for warnings, like assertions that only exist in debug builds""";

/// How long the app may take for a step. The slowest ones are gestures of a second.
const _freezeTimeout = Duration(seconds: 45);

late final String _device;

Future<void> main(List<String> arguments) async {
  final options = <String, String>{};
  for (final argument in arguments) {
    final match = RegExp(r"^--(minutes|session|seed|device|restart)=(.+)$|^--(no-build|strict)$").firstMatch(argument);
    if (match == null) {
      stderr.writeln(_usage);
      exit(64);
    }
    options[match[1] ?? match[3]!] = match[2] ?? "";
  }
  final duration = Duration(seconds: (double.parse(options["minutes"] ?? "10") * 60).round());
  final session = Duration(seconds: (double.parse(options["session"] ?? "3") * 60).round());
  final seed = int.parse(options["seed"] ?? "${Random().nextInt(1000000)}");

  _device = options["device"] ?? await _findEmulator();
  // The data of the app gets deleted, which must not happen on the phone of someone who uses it.
  if ((await _adb(["shell", "getprop", "ro.kernel.qemu"])).trim() != "1" && !_device.startsWith("emulator-")) {
    stderr.writeln("$_device isn't an emulator");
    exit(1);
  }

  if (!options.containsKey("no-build")) await _build();
  await _install();

  final output = Directory("build/fuzz");
  if (output.existsSync()) output.deleteSync(recursive: true);
  output.createSync(recursive: true);

  print("Fuzzing for ${duration.inSeconds} s with --seed=$seed");
  final report = _Report(output, seed, isStrict: options.containsKey("strict"));
  final watch = Stopwatch()..start();
  var wasRestarted = false;
  var restarts = 0, stepsBefore = 0;
  for (var i = 0; watch.elapsed < duration; i++) {
    final left = duration - watch.elapsed;
    // Every other time, the app starts with what it saved before.
    final current = _Session(report, i, seed + i, keepData: i.isOdd || wasRestarted);
    try {
      await current.run(left < session ? left : session);
      wasRestarted = current._isRestarting;
    } on _EmulatorLost {
      // Not the fault of the app, but what was found until then still counts.
      stderr.writeln("The emulator stopped after ${watch.elapsed.inSeconds} s");
      final command = options["restart"];
      if (command == null || report.steps == stepsBefore || !await _restartEmulator(command, ++restarts, output)) {
        await report.finish();
        exit(2);
      }
      stepsBefore = report.steps;
      wasRestarted = false;
    }
  }
  exit(await report.finish() ? 0 : 1);
}

Future<void> _build() async {
  final abi = (await _adb(["shell", "getprop", "ro.product.cpu.abi"])).trim();
  final platform = switch (abi) {
    "arm64-v8a" => "android-arm64",
    "armeabi-v7a" => "android-arm",
    _ => "android-x64",
  };
  final process = await Process.start(
    "flutter",
    ["build", "apk", "--debug", "--target=fuzz/app/main.dart", "--target-platform=$platform"],
    mode: ProcessStartMode.inheritStdio,
    runInShell: true,
  );
  final code = await process.exitCode;
  if (code != 0) exit(code);
}

Future<void> _install() async {
  await _adb(["install", "-r", "-g", _apk], timeout: const Duration(minutes: 5));
  await _adb(["shell", "rm", "-rf", _deviceDir]);
  await _adb(["push", "fuzz/media", _deviceDir]);
}

/// Returns false if it doesn't work. What the emulator prints may say why it stopped.
Future<bool> _restartEmulator(String command, int count, Directory output) async {
  final log = "${output.path}/emulator_$count.log";
  await Process.start("sh", ["-c", "($command) > $log 2>&1"], mode: ProcessStartMode.detached);
  final watch = Stopwatch()..start();
  while (watch.elapsed < const Duration(minutes: 5)) {
    await Future<void>.delayed(const Duration(seconds: 3));
    try {
      if ((await _adb(["shell", "getprop", "sys.boot_completed"], canFail: true)).trim() != "1") continue;
      // It's slow just after starting.
      await Future<void>.delayed(const Duration(seconds: 10));
      await _install();
      print("Started the emulator again");
      return true;
    } on _EmulatorLost {
      // Not started yet.
    } on ProcessException {
      // Some services of Android start later.
    }
  }
  stderr.writeln("Couldn't start the emulator again, see $log");
  return false;
}

Future<String> _findEmulator() async {
  final result = await Process.run("adb", ["devices"]);
  final emulators = RegExp(r"^(emulator-\d+)\s+device", multiLine: true).allMatches(result.stdout as String).toList();
  if (emulators.length == 1) return emulators.single[1]!;
  stderr.writeln(emulators.isEmpty ? "No emulator is running" : "Choose an emulator with --device");
  exit(1);
}

Future<String> _adb(
  List<String> arguments, {
  bool canFail = false,
  Duration timeout = const Duration(minutes: 1),
}) async {
  final process = await Process.start("adb", ["-s", _device, ...arguments]);
  const decoder = Utf8Decoder(allowMalformed: true);
  final outputs = [process.stdout, process.stderr].map((stream) => stream.transform(decoder).join()).toList();
  // It waits forever if the emulator hangs.
  final exitCode = await process.exitCode.timeout(
    timeout,
    onTimeout: () {
      process.kill();
      throw const _EmulatorLost();
    },
  );
  final [stdout, stderr] = await Future.wait(outputs);
  if (exitCode != 0 && stderr.contains(RegExp(r"device .*(not found|offline)|no devices|error: closed"))) {
    throw const _EmulatorLost();
  }
  if (exitCode != 0 && !canFail) throw ProcessException("adb", arguments, "$stdout$stderr", exitCode);
  return stdout;
}

class _EmulatorLost implements Exception {
  const _EmulatorLost();
}

/// The time from the start to the end of the app.
class _Session {
  _Session(this.report, this.index, this.seed, {required this.keepData});

  final _Report report;
  final int index, seed;
  final bool keepData;

  final _sinceStep = Stopwatch();
  final _recent = <String>[];
  _Problem? _current;
  bool _hasCrashed = false;

  /// Set when the app restarts itself, which starts another session.
  bool _isRestarting = false;

  Future<void> run(Duration duration) async {
    print("Session $index${keepData ? ", with the data of the previous one" : ""}");
    await _adb(["shell", "am", "force-stop", _package]);
    if (!keepData) await _adb(["shell", "pm", "clear", _package]);
    await _adb(["shell", "pm", "grant", _package, "android.permission.RECORD_AUDIO"]);
    await _adb(["shell", "settings", "put", "global", "hide_error_dialogs", "1"]);
    await _adb([
      "shell",
      "run-as",
      _package,
      "sh",
      "-c",
      "'mkdir -p files/fuzz && cp $_deviceDir/* files/fuzz/ "
          "&& echo $seed > files/fuzz/seed.txt'",
    ]);

    await _adb(["logcat", "-b", "all", "-c"], canFail: true);
    final logcat = await Process.start("adb", ["-s", _device, "logcat", "-b", "main,system,crash", "-v", "time"]);
    final logFile = File("${report.output.path}/session_$index.log").openWrite();
    final reading = logcat.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((
          line,
        ) {
          logFile.writeln(line);
          _read(line);
        })
        .asFuture<void>();
    logcat.stderr.drain<void>().ignore();

    try {
      await _watch(duration);
    } finally {
      logcat.kill();
      await reading;
      await logFile.close();
    }
    if (report.steps == 0) {
      stderr.writeln("The monkey didn't start, see ${report.output.path}/session_$index.log");
      exit(1);
    }
  }

  Future<void> _watch(Duration duration) async {
    final watch = Stopwatch()..start();
    _sinceStep.start();
    await _open();
    final random = Random(seed);
    var nextBackground = const Duration(seconds: 25);
    while (watch.elapsed < duration && !_hasCrashed && !_isRestarting) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (_sinceStep.elapsed > _freezeTimeout) {
        await _stopWith("Freeze", "The app did nothing for ${_freezeTimeout.inSeconds} s.");
      } else if (!await _isRunning()) {
        // The log says why, unless Android killed it.
        await Future<void>.delayed(const Duration(seconds: 3));
        // It can be missed once while it starts on a slow emulator.
        if (!_hasCrashed && !_isRestarting && !await _isRunning()) {
          await _stopWith("Killed", "The app was closed without a crash, for example to free memory.");
        }
      } else if (watch.elapsed > nextBackground) {
        // Videos and recordings have to survive this.
        await _adb(["shell", "input", "keyevent", "HOME"]);
        await Future<void>.delayed(Duration(milliseconds: 200 + random.nextInt(3000)));
        await _open();
        nextBackground = watch.elapsed + Duration(seconds: 15 + random.nextInt(30));
      }
    }
    // Lets what follows a crash arrive.
    if (_hasCrashed) await Future<void>.delayed(const Duration(seconds: 2));
    await _adb(["shell", "am", "force-stop", _package]);
  }

  Future<bool> _isRunning() async => (await _adb(["shell", "pidof", _package], canFail: true)).trim().isNotEmpty;

  Future<void> _open() => _adb(["shell", "am", "start", "-n", "$_package/.MainActivity"]);

  Future<void> _stopWith(String kind, String details) async {
    _hasCrashed = true;
    _add(_Problem(kind, isFailure: true)..details.add(details));
  }

  void _read(String line) {
    final fuzz = RegExp(r"flutter\s*\(\s*\d+\): (FUZZ(?:-([A-Z]+))?)(?: (.*))?$").firstMatch(line);
    if (fuzz != null) return _readFuzz(fuzz[2], fuzz[3] ?? "");

    // A crash in Kotlin, then in C++. Each has its own format.
    if (line.contains("AndroidRuntime") && line.contains("FATAL EXCEPTION") ||
        line.contains(RegExp(r"F/libc\s.*Fatal signal"))) {
      _crash = _Problem(line.contains("Fatal signal") ? "Native crash" : "Crash", isFailure: true);
      _crash!.details.add(_message(line));
    } else if (_crash != null && line.contains(RegExp(r"E/AndroidRuntime|F/DEBUG"))) {
      _crash!.details.add(_message(line));
      _addCrash();
    } else if (line.contains("ANR in $_package")) {
      _hasCrashed = true;
      _add(_Problem("App isn't responding", isFailure: true)..details.add(_message(line)));
    }
  }

  _Problem? _crash;
  Timer? _crashTimer;

  /// Once all lines of the crash were read. Other apps can crash too.
  void _addCrash() {
    _crashTimer?.cancel();
    _crashTimer = Timer(const Duration(seconds: 1), () {
      final crash = _crash!;
      _crash = null;
      if (!crash.details.any((line) => line.contains(_package))) return;
      _hasCrashed = true;
      final lines = crash.details.map((line) => line.trim());
      final cause = lines.lastWhere(
        (line) => line.startsWith("Caused by: ") || line.contains(RegExp(r"^(Abort message|signal \d+)")),
        orElse: () => lines.firstWhere((line) => line.contains(RegExp(r"^[\w.$]+(Exception|Error)")), orElse: () => ""),
      );
      final frame = lines.firstWhere(
        (line) => line.contains("libstickers.so") && line.startsWith("#") || line.startsWith("at $_package"),
        orElse: () => "",
      );
      // Addresses differ each time.
      crash.name = "${crash.name}: $cause $frame".replaceAll(RegExp(r"0x[0-9a-f]+|\b[0-9a-f]{8,}\b"), "").trim();
      _add(crash);
    });
  }

  static String _message(String line) => line.replaceFirst(RegExp(r"^.*?\(\s*\d+\): ?"), "");

  void _readFuzz(String? kind, String message) {
    switch (kind) {
      case null:
        if (message.startsWith("step ")) {
          _sinceStep.reset();
          report.steps++;
        } else if (message == "restart") {
          _isRestarting = true;
        } else if (message.startsWith("reached ")) {
          report.pages.add(message.substring("reached ".length));
        }
        if (message.startsWith("step ")) return;
        _recent.add(message);
        if (_recent.length > 25) _recent.removeAt(0);
      case "ERROR" || "WARNING":
        _current = _Problem(message, isFailure: kind == "ERROR" || report.isStrict);
      case "DETAILS":
        _current?.details.add(message);
      case "END":
        if (_current != null) _add(_current!);
        _current = null;
    }
  }

  void _add(_Problem problem) {
    problem.before.addAll(_recent);
    problem.session = index;
    report.add(problem);
  }
}

class _Problem {
  _Problem(this.name, {required this.isFailure});

  String name;
  final bool isFailure;
  final details = <String>[];

  /// What the monkey did last.
  final before = <String>[];
  late final int session;
  int count = 1;
  String? screenshot;
}

class _Report {
  _Report(this.output, this.seed, {required this.isStrict});

  final Directory output;
  final int seed;
  final bool isStrict;
  final problems = <String, _Problem>{};
  final pages = <String>{};
  int steps = 0;
  final _screenshots = <Future<void>>[];

  void add(_Problem problem) {
    final known = problems[problem.name];
    if (known != null) {
      known.count++;
      return;
    }
    problems[problem.name] = problem;
    print("  ${problem.isFailure ? "FAILURE" : "warning"}: ${problem.name}");
    _screenshots.add(_takeScreenshot(problem, "problem_${problems.length}.png"));
  }

  Future<void> _takeScreenshot(_Problem problem, String name) async {
    final result = await Process.run("adb", ["-s", _device, "exec-out", "screencap", "-p"], stdoutEncoding: null);
    if (result.exitCode != 0) return;
    await File("${output.path}/$name").writeAsBytes(result.stdout as List<int>);
    problem.screenshot = name;
  }

  /// Returns whether there were no failures.
  Future<bool> finish() async {
    await Future.wait(_screenshots);
    final failures = problems.values.where((problem) => problem.isFailure).toList();
    final warnings = problems.values.where((problem) => !problem.isFailure).toList();
    final text = StringBuffer()
      ..writeln("# Fuzzing the app: ${failures.isEmpty ? "no failures" : "${failures.length} different failures"}")
      ..writeln("\n$steps steps with `--seed=$seed`. Reached: ${(pages.toList()..sort()).join(", ")}");
    for (final problem in [...failures, ...warnings]) {
      text
        ..writeln("\n## ${problem.isFailure ? "" : "Warning: "}${problem.name}")
        ..writeln(
          "\nSeen ${problem.count} times, first in session_${problem.session}.log"
          "${problem.screenshot == null ? "" : " and ${problem.screenshot}"}. What was done before:\n",
        )
        ..writeln(problem.before.map((line) => "    $line").join("\n"))
        ..writeln("\nDetails:\n")
        ..writeln(problem.details.take(80).map((line) => "    $line").join("\n"));
    }
    File("${output.path}/report.md").writeAsStringSync("$text");
    final summary = Platform.environment["GITHUB_STEP_SUMMARY"];
    if (summary != null) File(summary).writeAsStringSync("$text", mode: FileMode.append);
    print("$steps steps, ${failures.length} failures, ${warnings.length} warnings. See ${output.path}/report.md");
    return failures.isEmpty;
  }
}
