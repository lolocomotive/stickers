import 'package:stickers/src/telemetry/telemetry.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mejoras_flags.dart';

/// Pantalla con un check por cada mejora experimental registrada.
class MejorasPage extends StatefulWidget {
  const MejorasPage({super.key});

  static const routeName = "/settings/mejoras";

  @override
  State<MejorasPage> createState() => _MejorasPageState();
}

class _MejorasPageState extends State<MejorasPage> {
  SharedPreferences? _prefs;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _prefs = p);
    });
  }

  @override
  Widget build(BuildContext context) {
    final prefs = _prefs;
    return Scaffold(
      appBar: AppBar(title: const Text("Mejoras experimentales")),
      body: prefs == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                for (final m in MejorasFlags.mejoras)
                  CheckboxListTile(
                    title: Text(m.titulo),
                    subtitle: Text(m.descripcion),
                    value: MejorasFlags.isEnabled(prefs, m.clave),
                    onChanged: (v) async {
                      Telemetry.event('setting', {'target': 'mejora.${m.clave}', 'detail': v ?? false});
                      await MejorasFlags.setEnabled(prefs, m.clave, v ?? false);
                      if (mounted) setState(() {});
                    },
                  ),
              ],
            ),
    );
  }
}
