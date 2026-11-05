# CleanFrame for Android TV / Google TV

An Android TV port of [CleanFrame](https://github.com/nthnclrk/CleanFrame) (upstream commit in `upstream/COMMIT`)
built for a Sony Bravia running Android TV OS 12. The upstream web interface runs unchanged inside a
full-screen WebView; only the Samsung-specific parts were replaced:

| Upstream (Samsung Tizen) | This port (Android TV) |
| --- | --- |
| `device.js` → `tizen.application` | `web/device.js` → `CleanFrameAndroid` Java bridge |
| Launch Tizen app IDs | Launch Android packages (Netflix `com.netflix.ninja`, YouTube `com.google.android.youtube.tv`, …) |
| Art Mode | Screensaver (Android "Daydream") |
| Samsung Home / settings | Google TV Home / Android Settings |
| HDMI via `tizen.tvwindow` | HDMI via `TvInputManager` + passthrough channel intent |

Labels saying "Samsung" were renamed in `web/main.js`; nothing else in the UI was changed.

## Build

```sh
sudo apt install aapt apksigner zipalign dalvik-exchange android-sdk-platform-23 default-jdk
./build.sh            # → dist/CleanFrame-androidtv.apk
```

The signing key is created in `.local/cleanframe.keystore` on the first build. Keep it: Android
only accepts an update signed with the same key.

## Install on the TV

You need **Developer options** on (Settings → System → About → click *Android TV OS build* 7×).

**Option A – from a computer with ADB (recommended):**

1. TV: Settings → System → Developer options → turn on **USB debugging** (on some Sony
   models also **Network debugging**/**ADB debugging**).
2. Find the TV's IP: Settings → Network & Internet → your network.
3. On the computer (same Wi-Fi), with [platform-tools](https://developer.android.com/tools/releases/platform-tools):
   ```sh
   adb connect <TV-IP>:5555      # accept the prompt on the TV
   adb install -r CleanFrame-androidtv.apk
   ```

**Option B – no computer:** install **Send Files to TV** on your phone and TV from Google Play, send
the APK, then open it on the TV and allow "Install unknown apps" for Send Files to TV when asked.
(A USB stick plus a file manager such as *File Commander* also works.)

CleanFrame then appears in the TV's app list.

## Make it the Home screen (optional)

Google TV doesn't let you pick a different home screen in its settings, so there are two ways:

**Gentle: remap the Home button.** Install *Button Mapper* from Google Play, give it Accessibility
access, and set Home → single press → *Launch app* → CleanFrame. Fully undoable by uninstalling.

**Stronger: turn off the stock launcher** (needs ADB; survives reboots, but system updates may undo it):

```sh
adb shell pm list packages | grep -E "launcherx|tvlauncher|setupwraith"   # see which exist
adb shell pm disable-user --user 0 com.google.android.apps.tv.launcherx
adb shell pm disable-user --user 0 com.google.android.tungsten.setupwraith
```

Press Home and pick CleanFrame (choose *Always*). **To undo:**

```sh
adb shell pm enable com.google.android.apps.tv.launcherx
adb shell pm enable com.google.android.tungsten.setupwraith
```

On a classic Android TV (non-Google TV) launcher, the package is `com.google.android.tvlauncher`
instead. With the stock launcher off you lose Google TV's recommendations and its *Inputs* button;
CleanFrame's **Settings → TV → Google TV Home** button won't be able to open it either.

## Notes / limitations

- Built against API 23 with Ubuntu's Android tools (Google's SDK download host was not reachable
  from the build machine). Targeting API 23 also means the app can see all installed apps without
  extra permissions.
- The bundled home tiles are upstream's defaults (Stremio, Netflix, Disney+, YouTube, Apple TV,
  Prime Video, ABC iview, SBS, Apple Music). A tile whose app isn't installed says so; use
  **Settings → Apps on Home** / **All apps** to choose your own, including any installed TV app.
- HDMI switching uses the standard Android TV passthrough intent. Most Sony TVs honour it, but it
  has not been tested on hardware yet.
- Licences: CleanFrame is MIT (`upstream/LICENSE`); fonts, photos and logos keep their own terms
  (`upstream/THIRD_PARTY_NOTICES.md`). Not affiliated with Sony, Google or Samsung.
