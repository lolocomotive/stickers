import 'dart:io';

import 'package:stickers/src/native_library.dart';

/// Why tests that need the native library can't run, or null if they can.
///
/// It's built with:
///
///     cmake -S android/app/src/main/cpp -B build/native -DCMAKE_BUILD_TYPE=Release
///     cmake --build build/native
final String? skipWithoutNativeLibrary = File(desktopLibraryPath).existsSync()
    ? null
    : "The native library isn't built for this computer, see test/native.dart";
