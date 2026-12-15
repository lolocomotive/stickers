import 'dart:ffi';
import 'dart:io';

/// The library with the code in android/app/src/main/cpp.
///
/// Tests use the one built by CMake for the computer they run on, see test/native.dart.
final DynamicLibrary nativeLibrary = DynamicLibrary.open(Platform.isAndroid ? 'libstickers.so' : desktopLibraryPath);

final String desktopLibraryPath =
    '${Directory.current.path}/build/native/libstickers.${switch (Platform.operatingSystem) {
      'windows' => 'dll',
      'macos' => 'dylib',
      _ => 'so',
    }}';
