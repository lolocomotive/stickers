# Telemetría en Grafana

La app envía errores, cierres/ANR, acciones del usuario y rendimiento a Loki
(`app="stickers"`), igual que LaNevera. Código: `lib/src/telemetry/` y
`android/app/src/main/kotlin/de/loicezt/stickers/NativeTelemetry.kt`.

## Configuración

En `.env` (raíz del repo, local) y en la credencial `ENV_FILE_BASE64` de la carpeta de Jenkins:

```
LOKI_PUSH_TOKEN=<el mismo del gateway de Loki>
# Opcional; por defecto https://loki.noelserver.uk
LOKI_URL=https://loki.noelserver.uk
```

Sin `LOKI_PUSH_TOKEN` no se recoge nada. Se puede desactivar en Ajustes → «Enviar diagnóstico».

## Panel

Grafana → Dashboards → New → Import → `stickers-dashboard.json`, eligiendo el data source Loki.
Para investigar un error, copia su `fingerprint` de «Errores más repetidos» en la variable
`fingerprint`: cada evento incluye pantalla, traza y las últimas acciones (`trail`).

## Eventos

| `kind` | Contenido |
|---|---|
| `error` (`level` warn/error) | `Telemetry.error/warn` y los fallos del vídeo nativo |
| `crash`, `anr` | excepciones no controladas (Flutter y Android), ANR y cierres nativos |
| `event` | `screen_view`, `tap`, `setting`, `sticker_added`, `shared_media`, … |
| `perf` | `app_start`, `screen_load`, `screen_time` (con fotogramas lentos), `operation` |

Herramientas medidas (`op`): `load_packs`, `fonts_load`, `fonts_list`, `font_download`,
`crop_sticker`, `video_load`, `video_trim`, `extract_video_frame`, `extract_image_frame`,
`animation_to_video`, `export_static`, `export_animated`, `whatsapp_send`, `export_pack`,
`import_pack`, `duplicate_pack`, `quick_add`, `tweet_download`.

Para medir algo nuevo: `Telemetry.measure('nombre', () => tarea())`. Para un error:
`Telemetry.error('Zona', 'qué pasó', e, st)`. Para un botón: `Telemetry.tap('pantalla.accion')`.

Privacidad: se redactan correos, tokens e identificadores; de los toques solo se guarda el nombre
del control. Los mensajes de error pueden incluir nombres de packs o de ficheros.
