#!/bin/bash
#
# install-root.sh (claude-byo-spike) - the Android build tools for the
# audio-anki spike. Runs as root at image build (install phase), from the
# bundle directory. Claude Code itself is installed by install.sh.
#
# Guarantees:
#   - Gradle is exactly GRADLE_VERSION, checked against the sha256 gradle.org
#     publishes; the Android command-line tools are the release Google's
#     package manifest lists as latest, checked against the manifest's checksum;
#   - the Android SDK holds exactly SDK_PACKAGES, with the SDK licences accepted
#     (the user agreed to that on 2026-12-12);
#   - a small Kotlin app using Vosk builds into an APK, then builds again
#     offline from the baked library cache alone; either failing fails the
#     build, so a working image can build the spike without network;
#   - the Vosk model is one that accepts a grammar at run time. Its publisher
#     offers no checksum to check it against.
#
# Layout, under /usr/local/share/sbx/claude-byo-spike:
#   gradle/            Gradle; gradle.properties there holds build defaults
#   android-sdk/       ANDROID_HOME
#   gradle-ro-cache/   GRADLE_RO_DEP_CACHE
#   vosk/<model>/      VOSK_MODEL_DIR
#
# Changing a version: AGP_VERSION and GRADLE_VERSION belong together (see the
# compatibility table in the Android Gradle plugin release notes), and the
# build-tools package is the AGP release's default. A project uses the baked
# cache only for the same versions, resolved from google() and mavenCentral().

set -euo pipefail

GRADLE_VERSION=9.6.0
AGP_VERSION=9.4.0
SDK_PACKAGES=("platform-tools" "platforms;android-37.0" "build-tools;36.0.0")
VOSK_VERSION=0.3.75
JNA_VERSION=5.18.1
VOSK_MODEL=vosk-model-small-en-us-0.15

DIR=/usr/local/share/sbx/claude-byo-spike
SDK="$DIR/android-sdk"
RO_CACHE="$DIR/gradle-ro-cache"
SDK_REPO=https://dl.google.com/android/repository

die()  { printf 'install-root.sh (claude-byo-spike): %s\n' "$*" >&2; exit 1; }
step() { printf 'install-root.sh (claude-byo-spike): %s\n' "$*"; }

arch="$(dpkg --print-architecture)"
[ "$arch" = amd64 ] || die "unsupported architecture '$arch': Google ships the Linux build tools for x86_64 only"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# JVM tools write below user.home; keep that out of the image.
mkdir -p "$work/home"
export JAVA_TOOL_OPTIONS="-Duser.home=$work/home"

# ------------------------------------------------------------------ Debian ---

step "JDK, ffmpeg, espeak-ng"
# The slim base image drops man page directories, which the JDK's
# update-alternatives calls expect.
mkdir -p /usr/share/man/man1
apt-get update
apt-get install -y --no-install-recommends openjdk-21-jdk-headless ffmpeg espeak-ng
apt-get clean
rm -rf /var/lib/apt/lists/*
java -version
ffmpeg -version | head -n 1
espeak-ng --version

rm -rf "$DIR"
install -d -m 0755 "$DIR" "$SDK/cmdline-tools" "$RO_CACHE" "$DIR/vosk"

# ------------------------------------------------------------------ Gradle ---

step "Gradle $GRADLE_VERSION"
zip="gradle-$GRADLE_VERSION-bin.zip"
curl -fsSL -o "$work/$zip" "https://services.gradle.org/distributions/$zip"
sum="$(curl -fsSL "https://services.gradle.org/distributions/$zip.sha256")"
printf '%s  %s\n' "$sum" "$work/$zip" | sha256sum -c --quiet - || die "$zip: sha256 mismatch"
unzip -q "$work/$zip" -d "$work"
mv "$work/gradle-$GRADLE_VERSION" "$DIR/gradle"

# Defaults for every build; a project's own gradle.properties overrides them.
# The SDK is read-only, so a missing package must fail plainly. Kotlin compiles
# inside Gradle's process, and the daemon exits after 10 idle minutes, to keep
# memory down.
cat > "$DIR/gradle/gradle.properties" <<'EOF'
org.gradle.jvmargs=-Xmx3g -XX:MaxMetaspaceSize=1g
org.gradle.daemon.idletimeout=600000
kotlin.compiler.execution.strategy=in-process
android.builder.sdkDownload=false
EOF

# ------------------------------------------------------------- Android SDK ---

step "Android command-line tools"
curl -fsSL -o "$work/repository.xml" "$SDK_REPO/repository2-3.xml"
# Prints "<file> <checksum type> <checksum>" for the Linux archive.
read -r file algo sum < <(python3 - "$work/repository.xml" <<'EOF'
import sys
import xml.etree.ElementTree as ET

for pkg in ET.parse(sys.argv[1]).getroot().iter("remotePackage"):
    if pkg.get("path") != "cmdline-tools;latest":
        continue
    for archive in pkg.iter("archive"):
        if archive.findtext("host-os") != "linux" or archive.findtext("host-arch") not in (None, "x64"):
            continue
        done = archive.find("complete")
        checksum = done.find("checksum")
        print(done.findtext("url").strip(), checksum.get("type", "sha1"), checksum.text.strip())
        sys.exit()
EOF
) || true
[ -n "${sum:-}" ] || die "no Linux archive of cmdline-tools;latest in $SDK_REPO/repository2-3.xml"
case "$algo" in
  sha1|sha-1)     check=sha1sum ;;
  sha256|sha-256) check=sha256sum ;;
  *) die "$file: unknown checksum type '$algo' in the manifest" ;;
esac
curl -fsSL -o "$work/cmdline-tools.zip" "$SDK_REPO/$file"
printf '%s  %s\n' "$sum" "$work/cmdline-tools.zip" | "$check" -c --quiet - || die "$file: checksum mismatch"
unzip -q "$work/cmdline-tools.zip" -d "$work"
mv "$work/cmdline-tools" "$SDK/cmdline-tools/latest"

step "Android SDK: ${SDK_PACKAGES[*]}"
sdkmanager="$SDK/cmdline-tools/latest/bin/sdkmanager"
# Process substitution: with `yes |`, pipefail would report yes's SIGPIPE.
"$sdkmanager" --sdk_root="$SDK" --licenses < <(yes) > "$work/licenses.log" \
  || { tail -n 20 "$work/licenses.log" >&2; die "accepting the SDK licences failed"; }
"$sdkmanager" --sdk_root="$SDK" "${SDK_PACKAGES[@]}" < <(yes) > "$work/sdk.log" \
  || { tail -n 20 "$work/sdk.log" >&2; die "installing the SDK packages failed"; }
for p in "${SDK_PACKAGES[@]}"; do
  [ -d "$SDK/${p//;//}" ] || die "sdkmanager reported success, but $SDK/${p//;//} is missing"
done
# Only needed for installing packages, and the SDK is read-only from here on.
rm -rf "$SDK/cmdline-tools"

# -------------------------------------------------------------- Vosk model ---

step "$VOSK_MODEL"
curl -fsSL -o "$work/vosk.zip" "https://alphacephei.com/vosk/models/$VOSK_MODEL.zip"
unzip -q "$work/vosk.zip" -d "$DIR/vosk"
# Gr.fst marks a model whose vocabulary can be restricted at run time.
for f in am/final.mdl graph/Gr.fst; do
  [ -f "$DIR/vosk/$VOSK_MODEL/$f" ] || die "$VOSK_MODEL has no $f"
done

# ----------------------------------------------------------- library cache ---

app="$work/app"
mkdir -p "$app/src/main/kotlin/sbx/warmup"
cat > "$app/settings.gradle.kts" <<'EOF'
pluginManagement { repositories { google(); mavenCentral() } }
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = "warmup"
EOF
# The Kotlin plugin is built into AGP 9. The @aar forms are the ones Vosk's own
# Android example uses.
cat > "$app/build.gradle.kts" <<EOF
plugins { id("com.android.application") version "$AGP_VERSION" }

android {
    namespace = "sbx.warmup"
    compileSdk { version = release(37) { minorApiLevel = 0 } }
    defaultConfig {
        applicationId = "sbx.warmup"
        minSdk = 29
        targetSdk = 37
        versionCode = 1
        versionName = "1"
    }
}

dependencies {
    implementation("net.java.dev.jna:jna:$JNA_VERSION@aar")
    implementation("com.alphacephei:vosk-android:$VOSK_VERSION@aar")
}
EOF
cat > "$app/src/main/AndroidManifest.xml" <<'EOF'
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application android:label="warmup">
        <activity android:name=".Main" android:exported="true" />
    </application>
</manifest>
EOF
cat > "$app/src/main/kotlin/sbx/warmup/Main.kt" <<'EOF'
package sbx.warmup

import android.app.Activity
import org.vosk.Recognizer

class Main : Activity() {
    var recognizer: Recognizer? = null
}
EOF

# build_app <gradle user home> [args...] - build the APK from clean.
build_app() {
  local guh="$1"; shift
  rm -rf "$app/build" "$app/.gradle"
  ANDROID_HOME="$SDK" ANDROID_USER_HOME="$work/home" GRADLE_USER_HOME="$guh" \
    "$DIR/gradle/bin/gradle" -p "$app" --no-daemon --console=plain "$@" assembleDebug \
    && [ -n "$(find "$app/build/outputs/apk/debug" -name '*.apk' 2>/dev/null)" ]
}

step "building a test app to fill the library cache"
build_app "$work/gradle-online" || die "the test app does not build"

# Gradle's documented recipe for a read-only cache: modules-2 without its lock
# files and gc.properties.
cp -a "$work/gradle-online/caches/modules-2" "$RO_CACHE/"
find "$RO_CACHE" \( -name '*.lock' -o -name gc.properties \) -delete

step "building the test app again, offline, from the baked cache only"
GRADLE_RO_DEP_CACHE="$RO_CACHE" build_app "$work/gradle-offline" --offline \
  || die "the test app does not build offline from $RO_CACHE"

step "done: $(du -sh "$DIR" | cut -f1) in $DIR"
