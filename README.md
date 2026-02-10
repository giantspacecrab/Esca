<p align="center">
  <img src="assets/screenshots/app_icon.png" width="256" height="256">
</p>

# Esca

**Esca** is a Flutter-based mobile guitar tuner app that uses a custom implementation of the YIN pitch detection algorithm for accurate real-time tuning.

<p align="center">
    <img src="assets/screenshots/demo.gif" width="270" height="570"
</p>

## Instrument Support
Currently, **Esca** supports only 6-string guitars. However, support for other stringed instruments may be added in the future.

## Platform Support

- **Android**  
  Fully supported. Prebuilt APK files are available in the **Releases** section.

- **iOS**  
  The project includes iOS support; however, generating iOS builds requires access to the Apple development environment (macOS + Xcode).



## Features
- **Lightweight** and fast, with minimal dependencies
- **Optimized real-time pitch detection**: includes DC offset removal, frame confidence checks, and interpolation
- **Auto & Manual modes**: choose automatic string detection or select strings to tune manually
- **Supports multiple guitar tunings**
- **Adjustable concert pitch (A4)**


<p align="center">
  <img src="assets/screenshots/a4.png" width="256" height="512" style="margin-right: 20px;">
  <img src="assets/screenshots/tunings.png" width="256" height="512">
</p>

## External Packages Used
- [`audio_streamer`](https://pub.dev/packages/audio_streamer)
- [`permission_handler`](https://pub.dev/packages/permission_handler)
- [`flutter_launcher_icons`](https://pub.dev/packages/flutter_launcher_icons)



## Run Locally

```bash
git clone https://github.com/giantspacecrab/Esca.git
cd esca
flutter pub get
flutter run
