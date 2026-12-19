// The parts of the platform that would leave the app, replaced by ones that answer with files from [Media].
//
// Everything else is real: codecs, the code in Kotlin and C++, image editing, zip files, storage...

// ignore_for_file: depend_on_referenced_packages, invalid_use_of_visible_for_testing_member

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:share_handler_platform_interface/share_handler_platform_interface.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'log.dart';
import 'media.dart';

/// Files shared with the app while it's running.
final sharedMedia = StreamController<SharedMedia>.broadcast();

void installFakes(Media media, Random random) {
  ImagePickerPlatform.instance = _ImagePicker(media, random);
  FilePickerPlatform.instance = _FilePicker(media, random);
  ShareHandlerPlatform.instance = _ShareHandler(media, random);
  SharePlatform.instance = _Share(media);
  UrlLauncherPlatform.instance = _UrlLauncher();
  HttpOverrides.global = _Offline();
}

Future<SharedMedia> shareWithApp(Media media, Random random) async {
  final kind = MediaKind.values[random.nextInt(MediaKind.values.length)];
  final path = await media.pick(kind);
  return SharedMedia(
    attachments: [
      SharedAttachment(
        path: path,
        type: switch (kind) {
          MediaKind.image => SharedAttachmentType.image,
          MediaKind.gif => SharedAttachmentType.image,
          MediaKind.video => SharedAttachmentType.video,
          MediaKind.sound => SharedAttachmentType.audio,
          MediaKind.pack => SharedAttachmentType.file,
        },
      ),
    ],
  );
}

/// Runs the app like [WidgetsFlutterBinding], but keeps some messages from reaching Android.
class FuzzBinding extends WidgetsFlutterBinding {
  FuzzBinding(this._media);

  final Media _media;

  @override
  BinaryMessenger createBinaryMessenger() => _Messenger(super.createBinaryMessenger(), _media);
}

class _Messenger implements BinaryMessenger {
  _Messenger(this._real, this._media);

  final BinaryMessenger _real;
  final Media _media;

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    switch (channel) {
      case "flutter/platform":
        // Closes the app.
        if (const JSONMethodCodec().decodeMethodCall(message).method == "SystemNavigator.pop") {
          return Future.value(const JSONMethodCodec().encodeSuccessEnvelope(null));
        }
      case "restart":
        isRestarting = true;
        log("restart");
        return Future.value(const StandardMethodCodec().encodeSuccessEnvelope("ok"));
      case "de.loicezt.stickers/sound":
        final call = const StandardMethodCodec().decodeMethodCall(message);
        if (call.method == "pickFile") return _pickSound(call.arguments as String);
    }
    return _real.send(channel, message);
  }

  Future<ByteData?> _pickSound(String target) async {
    final path = await _media.pickMaybe([MediaKind.sound, MediaKind.video]);
    if (path != null) await File(path).rename(target);
    return const StandardMethodCodec().encodeSuccessEnvelope(path != null);
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) => _real.setMessageHandler(channel, handler);

  @override
  // ignore: deprecated_member_use
  Future<void> handlePlatformMessage(String channel, ByteData? data, PlatformMessageResponseCallback? callback) =>
      // ignore: deprecated_member_use
      _real.handlePlatformMessage(channel, data, callback);
}

class _ImagePicker extends ImagePickerPlatform {
  _ImagePicker(this._media, this._random);

  final Media _media;
  final Random _random;

  static XFile? _file(String? path) => path == null ? null : XFile(path);

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => _file(await _media.pickMaybe([MediaKind.image, MediaKind.gif]));

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async => [
    // Often a single one, which opens another page.
    for (var i = _random.nextBool() ? 1 : _random.nextInt(8); i > 0; i--)
      XFile(await _media.pick(_random.nextInt(5) == 0 ? MediaKind.gif : MediaKind.image)),
  ];

  @override
  Future<XFile?> getVideo({
    required ImageSource source,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    Duration? maxDuration,
  }) async => _file(await _media.pickMaybe([MediaKind.video, MediaKind.gif]));
}

/// The methods have many parameters that change between versions and don't matter here.
class _FilePicker with MockPlatformInterfaceMixin implements FilePickerPlatform {
  _FilePicker(this._media, this._random);

  final Media _media;
  final Random _random;

  @override
  dynamic noSuchMethod(Invocation invocation) => switch (invocation.memberName) {
    #pickFile => _pickFile(),
    #pickFiles => _pickFiles(),
    _ => super.noSuchMethod(invocation),
  };

  /// The app only uses this for videos.
  Future<PlatformFile?> _pickFile() async {
    final path = await _media.pickMaybe([MediaKind.video, MediaKind.gif]);
    return path == null ? null : _PickedFile(path);
  }

  /// The app only uses this for packs, but lets the user choose any file.
  Future<List<PlatformFile>> _pickFiles() async => [
    for (var i = _random.nextInt(4); i > 0; i--)
      _PickedFile(await _media.pick(_random.nextInt(8) == 0 ? MediaKind.image : MediaKind.pack)),
  ];
}

final class _PickedFile extends PlatformFile {
  _PickedFile(String path) : xFile = XFile(path);

  @override
  final XFile xFile;

  @override
  Uri get uri => Uri.file(xFile.path);

  @override
  String get name => uri.pathSegments.last;

  @override
  int? lengthSync() => File(xFile.path).lengthSync();

  @override
  Future<int> length() => xFile.length();

  @override
  Future<Uint8List> readAsBytes() => xFile.readAsBytes();

  @override
  Stream<Uint8List> readAsByteStream() => xFile.openRead();
}

class _ShareHandler with MockPlatformInterfaceMixin implements ShareHandlerPlatform {
  _ShareHandler(this._media, this._random);

  final Media _media;
  final Random _random;

  @override
  Future<SharedMedia?> getInitialSharedMedia() async =>
      _random.nextInt(4) == 0 ? await shareWithApp(_media, _random) : null;

  @override
  Stream<SharedMedia> get sharedMediaStream => sharedMedia.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Exported packs are picked again later.
class _Share with MockPlatformInterfaceMixin implements SharePlatform {
  _Share(this._media);

  final Media _media;

  @override
  Future<ShareResult> share(ShareParams params) async {
    for (final file in params.files ?? const <XFile>[]) {
      log("shared ${file.path.split("/").last}");
      await _media.keepExported(file.path);
    }
    return const ShareResult("", ShareResultStatus.success);
  }
}

class _UrlLauncher with MockPlatformInterfaceMixin implements UrlLauncherPlatform {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future.value(true);
}

/// Runs must not depend on servers, nor bother them.
class _Offline extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (uri, _, _) => Future.error(SocketException("Offline while fuzzing", port: uri.port));
}
