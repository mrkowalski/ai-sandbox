#!/bin/bash
#
# verify.sh (android) - bundle check run by the base verify.sh (check 15), as
# node, in a child process. The Android build tools: each baked tool runs, the
# SDK, library cache and Vosk model are in place and read-only, and Gradle's
# state directories are writable. A full app build is too slow for a start-time
# check; install-root.sh does one, offline, at image build.
#
# No `set -e`: every check runs and reports, whatever an earlier one found.

set -uo pipefail
. /usr/local/lib/sbx/verify-lib.sh

SP_DIR=/usr/local/share/sbx/android

# runs <label> <command...> - the command exits 0; prints its first useful line.
runs() {
  local label="$1" out rc; shift
  out=$(timeout 30 "$@" 2>&1)
  rc=$?
  out=$(grep -v -e '^Picked up JAVA_TOOL_OPTIONS' -e '^[[:space:]-]*$' <<<"$out" | head -n 1)
  if [ "$rc" -eq 0 ]; then
    ok "android: $label runs ($out)"
  else
    bad "android: $label failed (exit $rc)"
    [ -n "$out" ] && info "$out"
  fi
}
runs java java -version
runs javac javac -version
runs gradle gradle --version
runs aapt2 "$SP_DIR/android-sdk/build-tools/36.0.0/aapt2" version
runs ffmpeg ffmpeg -version
runs espeak-ng espeak-ng --version

for lang in en pl; do
  if espeak-ng --voices="$lang" 2>/dev/null | tail -n +2 | grep -q .; then
    ok "android: espeak-ng has a voice for '$lang'"
  else
    bad "android: espeak-ng has no voice for '$lang'"
  fi
done

# <env var>|<path that must exist below it>
for e in 'ANDROID_HOME|platforms/android-37.0/android.jar' \
         'GRADLE_RO_DEP_CACHE|modules-2/files-2.1/com.android.tools.build' \
         'VOSK_MODEL_DIR|graph/Gr.fst'; do
  k="${e%%|*}" p="${e#*|}"
  v="${!k:-}"
  if [ -z "$v" ] || [ ! -e "$v/$p" ]; then
    bad "android: $k ('${v:-<unset>}') does not contain $p"
  elif ( : > "$v/.verify-ro-probe.$$" ) 2>/dev/null; then
    rm -f "$v/.verify-ro-probe.$$"
    bad "android: $k ($v) is writable - it belongs on the read-only rootfs"
  else
    ok "android: $k is baked and read-only ($v)"
  fi
done

# Gradle executes aapt2 from its user home, so that one has to be exec-capable
# too. JVM_TMPDIR is covered by the base check of *TMPDIR variables.
probe="${GRADLE_USER_HOME:-/nonexistent}/.verify-exec-probe.$$"
if ( printf '#!/bin/sh\necho exec-ok\n' > "$probe" && chmod +x "$probe" ) 2>/dev/null &&
   [ "$("$probe" 2>/dev/null)" = exec-ok ]; then
  ok "android: GRADLE_USER_HOME is writable and exec-capable"
else
  bad "android: GRADLE_USER_HOME ('${GRADLE_USER_HOME:-<unset>}') is not writable or is noexec - builds would fail"
fi
rm -f "$probe" 2>/dev/null

probe="${ANDROID_USER_HOME:-/nonexistent}/.verify-write-probe.$$"
if ( : > "$probe" ) 2>/dev/null; then
  rm -f "$probe"
  ok "android: ANDROID_USER_HOME is writable"
else
  bad "android: ANDROID_USER_HOME ('${ANDROID_USER_HOME:-<unset>}') is not writable - the debug signing key cannot be kept"
fi

# Warnings only: the baked cache covers normal builds, and the firewall holds
# the addresses these names had at start, which can go stale.
for url in https://dl.google.com/dl/android/maven2/master-index.xml https://repo.maven.apache.org/maven2/; do
  if curl -sS -o /dev/null --connect-timeout 3 --max-time 5 "$url" 2>/dev/null; then
    ok "android: ${url#https://} is reachable"
  else
    warn "android: ${url#https://} is not reachable - only libraries already cached can be used"
  fi
done

verify_finish
