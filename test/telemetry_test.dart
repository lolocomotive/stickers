import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/telemetry/event_queue.dart';
import 'package:stickers/src/telemetry/loki_payload.dart';
import 'package:stickers/src/telemetry/redactor.dart';
import 'package:stickers/src/telemetry/screen_tracker.dart';
import 'package:stickers/src/telemetry/telemetry.dart';

class FakeCropPage extends StatelessWidget {
  const FakeCropPage({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold();
}

void main() {
  late Directory dir;
  late EventQueue queue;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('telemetry');
    queue = EventQueue(File('${dir.path}/q.jsonl'), maxEvents: 10);
    Telemetry.debugUse(queue);
  });

  tearDown(() {
    Telemetry.debugUse(null);
    dir.deleteSync(recursive: true);
  });

  List<Map<String, dynamic>> events() =>
      queue.peek(100, 1000000).map((l) => jsonDecode(l) as Map<String, dynamic>).toList();

  test('redacta correos, tokens e identificadores', () {
    final out = Redactor.redact('ana@x.com token=abc123 Bearer zzz.1 id aaaaaaaaaa1111111111');
    expect(out, '<email> token=<redacted> Bearer <redacted> id <id>');
    expect(Redactor.redact('sticker_12_1700000000000.webp'), 'sticker_12_1700000000000.webp');
  });

  test('la cola recorta los más antiguos y quita lo enviado', () {
    for (var i = 0; i < 12; i++) {
      queue.add('$i');
    }
    final all = queue.peek(100, 1000);
    expect(all.length, lessThanOrEqualTo(10));
    expect(all.last, '11');
    queue.remove(['11']);
    expect(queue.peek(100, 1000), isNot(contains('11')));
  });

  test('el cuerpo de Loki agrupa por etiquetas y descarta líneas corruptas', () {
    final body = jsonDecode(LokiPayload.build([
      '{"ts":5,"kind":"event","level":"info","build":"debug","version":"1","name":"tap"}',
      '{"ts":5,"kind":"event","level":"info","build":"debug","version":"1","name":"tap"}',
      'roto',
    ])) as Map<String, dynamic>;
    final stream = (body['streams'] as List).single;
    expect(stream['stream'], {'app': 'stickers', 'kind': 'event', 'level': 'info', 'build': 'debug', 'version': '1'});
    expect(stream['values'][0][0], '5000000');
    expect(stream['values'][1][0], '5000001');
    expect(LokiPayload.pushUrl('https://l.example/'), 'https://l.example/loki/api/v1/push');
  });

  test('un error lleva huella, traza y las últimas acciones, y se limita a 5 por hora', () {
    Telemetry.tap('crop.done');
    for (var i = 0; i < 8; i++) {
      Telemetry.error('Crop', 'No se pudo recortar', StateError('x'), StackTrace.current);
    }
    final errors = events().where((e) => e['kind'] == 'error').toList();
    expect(errors, hasLength(5));
    expect(errors.first['fingerprint'], isNotEmpty);
    expect(errors.first['exception'], 'StateError');
    expect(errors.first['trail'], contains('tap crop.done'));
  });

  test('measure registra duración y fallo sin tragarse el error', () async {
    expect(await Telemetry.measure('ok', () async => 1), 1);
    await expectLater(Telemetry.measure('mal', () async => throw StateError('x')), throwsStateError);
    final ops = events().where((e) => e['name'] == 'operation').map((e) => '${e['op']}:${e['ok']}');
    expect(ops, ['ok:true', 'mal:false']);
  });

  test('desactivada no guarda nada', () {
    Telemetry.debugUse(null);
    Telemetry.tap('x');
    expect(queue.peek(10, 1000), isEmpty);
  });

  testWidgets('las pantallas y diálogos se identifican por su widget', (tester) async {
    final tracker = ScreenTracker();
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: key, navigatorObservers: [tracker], home: const Scaffold()));
    key.currentState!.push(MaterialPageRoute<void>(builder: (_) => const FakeCropPage()));
    await tester.pumpAndSettle();
    showDialog<void>(context: key.currentContext!, builder: (_) => const AlertDialog(title: Text('t')));
    await tester.pumpAndSettle();
    key.currentState!.pop();
    await tester.pumpAndSettle();

    final views = events().where((e) => e['name'] == 'screen_view').map((e) => e['screen']).toList();
    expect(views, ['/', 'FakeCropPage', 'AlertDialog', 'FakeCropPage']);
    expect(events().where((e) => e['name'] == 'screen_time'), isNotEmpty);
    tracker.dispose();
  });
}
