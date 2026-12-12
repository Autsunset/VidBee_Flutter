# VidBee_Flutter 🐝

<p align="center">
  <img src="https://img.shields.io/github/license/Autsunset/VidBee_Flutter?style=flat-square" alt="License">
  <img src="https://img.shields.io/github/v/release/Autsunset/VidBee_Flutter?style=flat-square" alt="Release">
  <img src="https://img.shields.io/badge/Platform-Android-green?style=flat-square" alt="Platform">
  <img src="https://img.shields.io/github/stars/Autsunset/VidBee_Flutter?style=flat-square" alt="Stars">
</p>

**VidBee_Flutter** is a modern, cross-platform video downloader for Android built with Flutter. Powered by the legendary [yt-dlp](https://github.com/yt-dlp/yt-dlp) engine, it provides a seamless and intuitive experience for downloading videos and audios from 1000+ websites worldwide.

---

### Liquid Glass UI

- A new default interface with floating glass navigation, honey-gold accents,
  translucent panels, and redesigned download/history workspaces.
- Switch between **Liquid Glass** and the original **Classic** interface in
  **Settings -> Appearance -> Interface style**. The choice is saved locally;
  Light, Dark, and System mode remain separate preferences.
- Switching styles keeps the active tab, visited pages, and download state.
  High-contrast mode uses opaque surfaces, reduced-motion mode skips navigation
  animation, and long task lists avoid per-row backdrop blur.
- Visually inspired by
  [Liquid-Glass-Android](https://github.com/QWEA0/Liquid-Glass-Android).
  Implemented with Flutter drawing and bounded backdrop filters, not the
  Android library's native refraction or sensor-driven lighting pipeline.

---

### What's New in v2026.12.12

- Pause a download or queued task and resume it without starting a new history entry. After a restart, tap **Start queue** to run pending tasks. Manually paused items stay paused.
- Temporary network failures trigger up to two additional attempts. Resuming reuses the same file path; the server and format determine whether partial data can be reused.
- Each new file includes the task ID, so concurrent downloads with the same title no longer compete for one file. VidBee reports success only after resolving a non-empty media file.
- Changing the link clears the old preview. Switching audio/video modes selects an available format for the new mode.
- History loads in pages of 30. Progress updates refresh individual rows instead of rebuilding the entire list.
- Settings, download controls, errors and notifications use the app's supported languages.

### Android build checks

Pushes to `main` and pull requests run analysis and tests. To build signed APKs, run **Flutter Build Signed Release** manually on `main` (artifacts only) or a version tag (GitHub Release). The build checks the signing certificate, application ID, ABI and version against the previous release before uploading any APK.

### v2026.08.11.1

- Corrected premature completion events when no usable output file is produced.
- Prevented concurrent downloads from associating another task's newest file.
- Released completed queue slots immediately instead of waiting for path metadata.
- Rejected truncated in-app update APKs and removed partial downloads safely.
- Hardened WebView login and settings initialization against disposed-page callbacks.
- Expanded regression coverage for download lifecycle and update integrity.

---

### 📸 Screenshots (Classic)

| Link Parsing | Settings (1) |
| :---: | :---: |
| ![Parse Example](parse_example.jpg) | ![Settings 1](settings_1.jpg) |

| Settings (2) | Settings (3) |
| :---: | :---: |
| ![Settings 2](settings_2.jpg) | ![Settings 3](settings_3.jpg) |

---

### ✨ Key Features

- **🌍 Global Support**: Powered by `yt-dlp`, supports 1000+ sites including YouTube, TikTok, Instagram, Twitter, and Bilibili.
- **📲 Share to VidBee**: Import video links directly from the Android share sheet, even when the link is mixed with a title or caption.
- **🎨 Switchable UI**: Liquid Glass and Classic Material Design 3 interfaces with real-time progress tracking.
- **📚 Persistent History**: Download history is saved locally and remains available after restarting the app.
- **🔐 One-Click Login**: Built-in WebView login for platforms like Bilibili and YouTube to access restricted or high-quality content.
- **⚙️ Full Customization**:
  - Custom download paths and multiple quality options for video/audio.
  - **Adaptive Themes**: Support for Dark, Light, and System modes.
  - **Multi-language**: Available in English, Chinese, Japanese, and Korean.
  - **Advanced Tools**: Professional Cookie import and Custom User-Agent configuration.

---

### 📥 Quick Start

1. **Download**: Get the latest APK from [Latest Release](https://github.com/Autsunset/VidBee_Flutter/releases/latest) and install it on your Android device.
2. **Import a Link**: In your browser or video app, tap **Share** and select **VidBee_Flutter**. The download dialog opens with the link filled in. You can also copy the link and paste it into the app manually.
3. **Download**: Tap **Parse**, select a quality or audio format, then tap **Download**.

---

### 📖 Advanced Guides

#### <a name="cookie-import"></a>🍪 How to Import Cookies

Some restricted videos or high-quality streams require cookies. VidBee_Flutter supports importing cookies in **Netscape format**.

1. **Install Extension**: Install [Get cookies.txt LOCALLY](https://chrome.google.com/webstore/detail/get-cookiestxt-locally/ccmclabimipkeocclodkapndfdbobpph) on your desktop browser (Chrome/Edge).
2. **Login**: Log in to the target website (e.g., YouTube) in your browser.
3. **Export**: Click the extension icon, ensure **Netscape** format is selected, and click **Export** to download `cookies.txt`.
4. **Import**: Send the file to your phone and select it in VidBee_Flutter -> **Settings** -> **Cookie Management**.

> [!CAUTION]
> Cookies contain sensitive login information. **Never share your cookies.txt file** with others.

#### ⚠️ Custom User-Agent Tip

For sites like YouTube, the default UA might cause parsing failures. We recommend setting a real User-Agent from your current device (Search "My User Agent" in your browser) in the settings.

---

### 🛠️ Tech Stack

*   **Framework**: [Flutter](https://flutter.dev/) (Channel Stable)
*   **Engine**: [yt-dlp](https://github.com/yt-dlp/yt-dlp) via [extractor](https://pub.dev/packages/extractor)
*   **State Management**: [Riverpod](https://riverpod.dev/)
*   **Database**: [Drift](https://drift.simonbinder.eu/) (SQLite)
*   **UI**: Material Design 3

---

### 🤝 Contributing

We welcome any contributions! If you find a bug or have a feature proposal, please submit an [Issue](https://github.com/Autsunset/VidBee_Flutter/issues).

### 📄 License

This project is licensed under the [MIT License](LICENSE).

### 🙏 Acknowledgements

- [yt-dlp](https://github.com/yt-dlp/yt-dlp) - The powerful download engine
- [FFmpeg](https://ffmpeg.org/) - The multimedia framework for processing
- [VidBee (Desktop)](https://github.com/nexmoe/VidBee) - The project that inspired the original prototype
