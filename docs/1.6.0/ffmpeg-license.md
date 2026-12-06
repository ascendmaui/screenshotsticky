# ffmpeg licensing in ScreenshotSticky (LGPL-only)
ScreenshotSticky is closed-source and meant for the Mac App Store. FFmpeg is licensed under LGPL v2.1 or later,
unless it's built with `--enable-gpl` (which makes the whole build GPL) or `--enable-nonfree` (which can't be redistributed). So:

## Build rules
- Configure WITHOUT `--enable-gpl`, `--enable-version3`, or `--enable-nonfree`. Check that `ffmpeg -L`/`-buildconf` shows LGPL v2.1+ and that `--enable-gpl` doesn't appear.
- Allowed external libs are LGPL/BSD only: VideoToolbox, AudioToolbox, libopenh264 (BSD, optional), and libfreetype/fontconfig (FreeType License / MIT) for drawtext.
  No libx264, libx265, libxvid, libfdk-aac, frei0r, librubberband or vidstab.
- Example configure line:
  `./configure --prefix=$PREFIX --disable-gpl --disable-nonfree --disable-doc --disable-ffplay --enable-shared --disable-static \
   --enable-videotoolbox --enable-audiotoolbox --enable-libfreetype --arch=arm64 --target-os=darwin --cc=clang \
   --extra-cflags="-mmacosx-version-min=14.0" --extra-ldflags="-mmacosx-version-min=14.0"`
  (Also build x86_64 and lipo it into a universal binary.)
- Shipping form: a separate `ffmpeg` (and `ffprobe`) helper in Contents/Helpers, static executables linking only /usr/lib and /System.
  The app runs them as separate processes and doesn't statically link them, so the user can swap the libraries (LGPL §6).
- Sign the helpers with the hardened runtime before signing the app. For the MAS build, give each helper
  `com.apple.security.app-sandbox` + `com.apple.security.inherit` (Resources/FFmpegHelper.entitlements).
- `scripts/build-app.sh` copies Resources/Helpers/ffmpeg + ffprobe into Contents/Helpers/, copies
  Resources/Licenses and THIRD_PARTY_LICENSES into Contents/Resources, codesigns the helpers (hardened runtime,
  same SIGN_IDENTITY, timestamp) before signing the app, and fails loudly if the helpers are missing
  (run scripts/build-ffmpeg-lgpl.sh first). Resources/Helpers/ is gitignored (binaries); the licenses are tracked.

## Obligations met in the product
- THIRD_PARTY_LICENSES lists FFmpeg (LGPL-2.1-or-later), the full LGPL 2.1 text (Contents/Resources/Licenses/LGPL-2.1.txt), and the exact FFmpeg version, commit and configure line.
- A source offer in About > Acknowledgements and in docs: the exact FFmpeg source tarball plus build script is published on the GitHub release for every version (ffmpeg-<ver>-src.tar.xz + build-ffmpeg.sh). A written offer is valid for 3 years.
- No modifications to FFmpeg source, or else the patches are published alongside it.
- The app's EULA doesn't forbid reverse engineering for the purpose of debugging the LGPL library modifications.
- "This software uses code of FFmpeg (http://ffmpeg.org) licensed under the LGPLv2.1" appears in About and on the website.

## App Store note
Apple's terms add usage rules on top of distribution. Many App Store apps ship LGPL FFmpeg as dylibs/helpers, but
some lawyers consider LGPL §6 "relink" rights to be in tension with App Store DRM. Running FFmpeg as a separate,
user-replaceable helper plus publishing the source is the mitigation. That mitigation is the decision John delegated (Dec 5 2026). The free Redact feature uses only AVFoundation, so it's unaffected.
