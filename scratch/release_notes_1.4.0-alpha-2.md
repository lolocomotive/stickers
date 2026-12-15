This is the second alpha of 1.4.0. It adds bulk import, multi-selection, more export formats and a lot of new settings. Please report any bugs or feature requests through the issues.

**New since 1.4.0 Alpha 1**
- Bulk sticker import with optional cropping, and faster batch import
- Hold-and-drag multi-selection for stickers and packs
- Crop & speed settings for videos, plus a trim bar with thumbnails on the video crop page
- Animated GIF sticker support
- Export stickers in multiple formats, with a progress indicator
- Choose whether to export edit data, and edit stickers that have no editor data
- Open `.zip`, `.wastickers` and `.stickify` files directly
- "Clear drawings" button in the editor
- New settings: default fit mode, default aspect ratio, default video source, dynamic colors and accent color
- Settings page is now scrollable
- Brazilian Portuguese translation, thanks to @anokbass
- Portuguese language option in the settings, and remaining hard-coded strings are now localized

**Fixes**
- Editor data being lost when exporting and importing packs
- Video rotation and crop centering
- Lower memory usage in the gallery thumbnails
- Storage leaks and inconsistent file handling
- Export overlay text style

**Assets**
- `stickers-<commit>.apk` works on every device but is bigger.
- Pick the `arm64-v8a` APK if you're not sure which split to use (most modern phones). Use `armeabi-v7a` for older 32-bit phones and `x86_64` for emulators and Chromebooks.
