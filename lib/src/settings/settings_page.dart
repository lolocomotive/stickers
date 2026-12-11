import 'package:stickers/src/telemetry/telemetry.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:restart_app/restart_app.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/app.dart';
import 'package:stickers/src/constants.dart';
import 'package:stickers/src/dialogs/edit_quickmode_defaults_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/mejoras/mejoras_page.dart';
import 'package:url_launcher/url_launcher.dart';

import 'settings_controller.dart';

/// Displays the various settings that can be customized by the user.
///
/// When a user changes a setting, the SettingsController is updated and
/// Widgets that listen to the SettingsController are rebuilt.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.controller});

  static const routeName = "/settings";

  final SettingsController controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context)!.settings),
      ),
      body: SingleChildScrollView(child: Column(
        children: [
          // Mejoras experimentales: arriba para encontrarlas sin recorrer todos los ajustes
          ListTile(
            onTap: () => Navigator.of(context).pushNamed(MejorasPage.routeName),
            leading: const Icon(Icons.science_outlined),
            title: const Text("Mejoras experimentales"),
            subtitle: const Opacity(opacity: .7, child: Text("Activa funciones en pruebas")),
          ),
          ListTile(
            leading: const Icon(Icons.invert_colors),
            title: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(AppLocalizations.of(context)!.theme),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.only(left: 16, right: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      color: ElevationOverlay.applySurfaceTint(
                        Theme.of(context).colorScheme.surface,
                        Theme.of(context).colorScheme.primary,
                        2,
                      ),
                    ),
                    child: DropdownButton<ThemeMode>(
                      borderRadius: BorderRadius.circular(16),
                      dropdownColor: ElevationOverlay.applySurfaceTint(
                        Theme.of(context).colorScheme.surface,
                        Theme.of(context).colorScheme.primary,
                        4,
                      ),
                      underline: Container(),
                      value: controller.themeMode,
                      items: [
                        DropdownMenuItem(
                            value: ThemeMode.system,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Text(AppLocalizations.of(context)!.system),
                            )),
                        DropdownMenuItem(
                            value: ThemeMode.light,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Text(AppLocalizations.of(context)!.light),
                            )),
                        DropdownMenuItem(
                            value: ThemeMode.dark,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Text(AppLocalizations.of(context)!.dark),
                            )),
                      ],
                      onChanged: controller.updateThemeMode,
                    ),
                  ),
                ),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.language),
            title: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(AppLocalizations.of(context)!.language),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.only(left: 16, right: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      color: ElevationOverlay.applySurfaceTint(
                        Theme.of(context).colorScheme.surface,
                        Theme.of(context).colorScheme.primary,
                        2,
                      ),
                    ),
                    child: DropdownButton<String>(
                      borderRadius: BorderRadius.circular(16),
                      dropdownColor: ElevationOverlay.applySurfaceTint(
                        Theme.of(context).colorScheme.surface,
                        Theme.of(context).colorScheme.primary,
                        4,
                      ),
                      underline: Container(),
                      value: controller.locale,
                      items: [
                        DropdownMenuItem(
                            value: "en",
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Text("English"),
                            )),
                        DropdownMenuItem(
                            value: "fr",
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Text("Français"),
                            )),
                        DropdownMenuItem(
                            value: "de",
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Text("Deutsch"),
                            )),
                        DropdownMenuItem(
                            value: "ru",
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Text("Русский"),
                            )),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        StickersApp.of(context)!.setLocale(Locale.fromSubtags(languageCode: value));
                        controller.updateLocale(value);
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
          ListTile(
            onTap: () {
              controller.updateQuickMode(!controller.quickMode);
            },
            title: Text(AppLocalizations.of(context)!.quickMode),
            leading: const Icon(Icons.bolt),
            subtitle: Opacity(
              opacity: .7,
              child: Text(AppLocalizations.of(context)!.settings_quickmode_description),
            ),
            trailing: Switch(value: controller.quickMode, onChanged: controller.updateQuickMode),
          ),
          if (controller.quickMode)
            ListTile(
              onTap: () => _showQuickModeDefaultsDialog(context),
              leading: Icon(Icons.account_circle),
              subtitle: Opacity(
                  opacity: .7,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text("${AppLocalizations.of(context)!.title}: ${controller.defaultTitle}"),
                      Text("${AppLocalizations.of(context)!.author}: ${controller.defaultAuthor}")
                    ],
                  )),
              title: Text(AppLocalizations.of(context)!.quickModeDefaults),
              trailing: ElevatedButton(
                  onPressed: () => _showQuickModeDefaultsDialog(context),
                  child: Text(AppLocalizations.of(context)!.edit)),
            ),
          ListTile(
            onTap: () {
              Navigator.of(context).pushNamed("/settings/fonts");
            },
            leading: Icon(Icons.text_fields),
            title: Text(AppLocalizations.of(context)!.fontsManager),
            subtitle: Opacity(
              opacity: .7,
              child: Text(AppLocalizations.of(context)!.fontsManagerDetails),
            ),
          ),
          ListTile(
            title: Text(AppLocalizations.of(context)!.clearCache),
            subtitle: Opacity(
              opacity: .7,
              child: Text(AppLocalizations.of(context)!.thisWillRestart),
            ),
            onTap: () async {
              Telemetry.tap('settings.clear_cache');
              await Directory(cacheDir).delete(recursive: true);
              await (await getTemporaryDirectory()).delete(recursive: true);
              Restart.restartApp();
            },
            leading: Icon(Icons.storage),
            trailing: DefaultTextStyle(
              style: Theme.of(context).textTheme.bodyMedium!,
              child: CacheUseIndicator(),
            ),
          ),
          const _TelemetrySwitch(),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 24, vertical: 4),
            child: Divider(),
          ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(AppLocalizations.of(context)!.about),
            subtitle: info == null
                ? null
                : Opacity(
                    opacity: .7,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("${info!.appName} v${info!.version}+${info!.buildNumber}"),
                      ],
                    ),
                  ),
            trailing: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const LicensePage()),
                    ),
                child: Text(AppLocalizations.of(context)!.licences)),
          ),
          ListTile(
            onTap: () {
              String url = "https://github.com/lolocomotive/stickers";
              Telemetry.tap('settings.github');
              launchUrl(Uri.parse(url));
            },
            leading: Icon(Icons.code),
            title: Text("GitHub"),
            subtitle: Opacity(
              opacity: .7,
              child: Text(AppLocalizations.of(context)!.sourceOnGithub),
            ),
            trailing: Icon(Icons.open_in_new),
          )
        ],
      )),
    );
  }

  void _showQuickModeDefaultsDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => EditQuickmodeDefaultsDialog(
        settingsController: controller,
      ),
    );
  }
}

/// Interruptor del envío de errores, acciones y rendimiento a Grafana.
class _TelemetrySwitch extends StatefulWidget {
  const _TelemetrySwitch();

  @override
  State<_TelemetrySwitch> createState() => _TelemetrySwitchState();
}

class _TelemetrySwitchState extends State<_TelemetrySwitch> {
  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      secondary: const Icon(Icons.monitor_heart_outlined),
      title: const Text("Enviar diagnóstico"),
      subtitle: const Opacity(opacity: .7, child: Text("Errores, acciones y rendimiento anónimos")),
      value: Telemetry.enabled,
      onChanged: (value) async {
        await Telemetry.setEnabled(value);
        if (mounted) setState(() {});
      },
    );
  }
}

class CacheUseIndicator extends StatelessWidget {
  const CacheUseIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
        future: _getCacheSize(),
        builder: (context, snapshot) {
          if (snapshot.hasData) {
            int size = snapshot.data!;
            if (size >= 1000000000) {
              return Text("${size.toStringAsPrecision(2)} GB");
            } else if (size >= 1000000) {
              return Text("${(size / 1000000).toStringAsPrecision(3)} MB");
            } else if (size >= 1000) {
              return Text("${(size / 1000).toStringAsPrecision(3)} KB");
            } else {
              return Text("$size B");
            }
          } else {
            return CircularProgressIndicator();
          }
        });
  }

  Future<int> _getCacheSize() async {
    int totalSize = 0;
    await Directory(cacheDir).list(recursive: true, followLinks: false).forEach((FileSystemEntity entity) {
      if (entity is File) {
        totalSize += entity.lengthSync();
      }
    });
    await (await getTemporaryDirectory()).list(recursive: true, followLinks: false).forEach((FileSystemEntity entity) {
      if (entity is File) {
        totalSize += entity.lengthSync();
      }
    });

    return totalSize;
  }
}
