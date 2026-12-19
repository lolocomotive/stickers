// The app, used by a monkey. Started by fuzz/run.dart, see there.

import 'dart:io';
import 'dart:math';

// ignore: depend_on_referenced_packages
import 'package:path_provider/path_provider.dart';
import 'package:stickers/main.dart' as app;

import 'fakes.dart';
import 'log.dart';
import 'media.dart';
import 'monkey.dart';

void main() async {
  // The directory is filled by run.dart. It's found without plugins, as they need the binding.
  final package = File("/proc/self/cmdline").readAsStringSync().split("\u0000").first;
  final source = Directory("/data/data/$package/files/fuzz");
  final seed = int.parse(File("${source.path}/seed.txt").readAsStringSync().trim());

  // Separate, so that the choices of the monkey don't depend on what the app picks.
  final media = Media(source, Random(seed));
  FuzzBinding(media);
  catchErrors();
  // Files are only deleted by the app if they are in its temporary directory.
  final temporary = (await getTemporaryDirectory()).path;
  media.output = Directory("$temporary/picked");
  installFakes(media, Random(seed + 1));
  app.main();
  await Monkey(media, Random(seed + 2)).run();
}
