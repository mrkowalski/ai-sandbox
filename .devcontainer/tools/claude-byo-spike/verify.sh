#!/bin/bash
#
# verify.sh (claude-byo-spike) - bundle check run by the base verify.sh (check 15),
# as node, in a child process. The `claude-byo` bundle's checks (keep the two in
# step): the container env carries this bundle's model, effort level and feature
# switches; Claude Code's managed settings run the host-only guard hook, bypass
# permissions without a prompt, and disable claude.ai skill and plugin sync and
# claude.ai connectors; the sandbox policy is the managed CLAUDE.md; the
# installed release is the one a `version` pin asked for; none of the variables
# that suppress the feedback survey is set (container env or any settings
# `env`); and the hook blocks and allows the right commands.
#
# Then the Android build tools: each baked tool runs, the SDK, library cache and
# Vosk model are in place and read-only, and Gradle's state directories are
# writable. A full app build is too slow for a start-time check; install-root.sh
# does one, offline, at image build.
#
# No `set -e`: every check runs and reports, whatever an earlier one found.

set -uo pipefail
. /usr/local/lib/sbx/verify-lib.sh

CC_SETTINGS=/etc/claude-code/managed-settings.json
CC_GUARD=/etc/claude-code/host-only-guard.sh

if [ -r "$CC_SETTINGS" ] && grep -qF "$CC_GUARD" "$CC_SETTINGS"; then
  ok "claude-byo-spike: managed settings register $CC_GUARD as a PreToolUse hook"
else
  bad "claude-byo-spike: $CC_SETTINGS does not reference $CC_GUARD - the guard would never run"
fi

if [ "$(jq -r '.permissions.defaultMode // ""' "$CC_SETTINGS" 2>/dev/null)" = bypassPermissions ] &&
   [ "$(jq -r '.skipDangerousModePermissionPrompt // false' "$CC_SETTINGS" 2>/dev/null)" = true ]; then
  ok "claude-byo-spike: managed settings bypass permissions with no confirmation prompt"
else
  bad "claude-byo-spike: managed settings do not set defaultMode bypassPermissions and skipDangerousModePermissionPrompt"
fi

if jq -e '.syncClaudeAiSkills == false and .syncClaudeAiPlugins == false' "$CC_SETTINGS" >/dev/null 2>&1; then
  ok "claude-byo-spike: managed settings disable claude.ai skill and plugin sync"
else
  bad "claude-byo-spike: managed settings do not set syncClaudeAiSkills and syncClaudeAiPlugins false"
fi

# Connectors are proxied through api.anthropic.com, so the firewall cannot
# stop them reaching services outside the whitelist.
if jq -e '.disableClaudeAiConnectors == true' "$CC_SETTINGS" >/dev/null 2>&1; then
  ok "claude-byo-spike: managed settings disable claude.ai connectors"
else
  bad "claude-byo-spike: managed settings do not set disableClaudeAiConnectors true"
fi

if cmp -s /etc/claude-code/CLAUDE.md "$HOST_ONLY_POLICY"; then
  ok "claude-byo-spike: /etc/claude-code/CLAUDE.md is the sandbox policy"
else
  bad "claude-byo-spike: /etc/claude-code/CLAUDE.md is missing or differs from $HOST_ONLY_POLICY"
fi

for cmd in 'git commit -m x' 'git status'; do
  want=$([ "$cmd" = 'git status' ] && echo 0 || echo 2)
  out=$(jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' | "$CC_GUARD" 2>&1)
  rc=$?
  if [ "$rc" -eq "$want" ]; then
    ok "claude-byo-spike: hook adapter exits $rc for '$cmd'"
  else
    bad "claude-byo-spike: hook adapter exited $rc for '$cmd', expected $want"
    [ -n "$out" ] && info "$(head -n 1 <<<"$out")"
  fi
done

# The env comes from this bundle's tool.conf through the generated config's
# containerEnv; a missing value means claude would run with its own defaults.
for kv in CLAUDE_CODE_DISABLE_AGENT_VIEW=1 CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 \
          DISABLE_AUTOUPDATER=1 ANTHROPIC_MODEL=claude-opus-5-5 CLAUDE_CODE_EFFORT_LEVEL=medium; do
  k="${kv%%=*}" want="${kv#*=}"
  if [ "${!k:-}" = "$want" ]; then
    ok "claude-byo-spike: $k=$want in the container env"
  else
    bad "claude-byo-spike: $k is '${!k:-<unset>}', expected '$want'"
  fi
done

# Any of these, set to any value, suppresses Claude Code's feedback survey.
# Claude Code also applies a settings file's `env`, so the managed, user
# (config volume) and project settings are checked as well as the process env.
SURVEY_OFF_VARS=(CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY DISABLE_TELEMETRY DO_NOT_TRACK
                 CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC)
survey_files=("$CC_SETTINGS" "${CLAUDE_CONFIG_DIR:-/home/node/.claude}/settings.json")
if [ -n "${SBX_WORKSPACE:-}" ]; then
  survey_files+=("$SBX_WORKSPACE/.claude/settings.json" "$SBX_WORKSPACE/.claude/settings.local.json")
fi
for k in "${SURVEY_OFF_VARS[@]}"; do
  where=()
  [ -n "${!k+x}" ] && where+=("container env")
  for f in "${survey_files[@]}"; do
    [ -r "$f" ] || continue
    if ! jq -e . "$f" >/dev/null 2>&1; then
      where+=("$f (not valid JSON, cannot tell)")
    elif jq -e --arg k "$k" '.env // {} | has($k)' "$f" >/dev/null 2>&1; then
      where+=("$f")
    fi
  done
  if [ "${#where[@]}" -eq 0 ]; then
    ok "claude-byo-spike: $k is not set"
  else
    bad "claude-byo-spike: $k is set (in: $(IFS=,; echo "${where[*]}")) - the feedback survey would not appear"
  fi
done

# `claude --version` prints "<release> (Claude Code)".
installed=$(claude --version 2>/dev/null | head -n 1)
installed="${installed%% *}"
if ! want=$(bundle_version claude-byo-spike); then
  bad "claude-byo-spike: no version entry in $TOOL_VERSIONS_LIST - cannot tell what was requested"
elif [ -z "$installed" ]; then
  bad "claude-byo-spike: 'claude --version' printed nothing"
elif [ "$want" = latest ]; then
  ok "claude-byo-spike: installed release $installed (unpinned; latest when the image was built)"
elif [ "$installed" = "$want" ]; then
  ok "claude-byo-spike: installed release $installed matches the pin"
else
  bad "claude-byo-spike: installed release $installed, but the config pins $want"
fi

# ----------------------------------------------------- Android build tools ---

SP_DIR=/usr/local/share/sbx/claude-byo-spike

# runs <label> <command...> - the command exits 0; prints its first useful line.
runs() {
  local label="$1" out rc; shift
  out=$(timeout 30 "$@" 2>&1)
  rc=$?
  out=$(grep -v -e '^Picked up JAVA_TOOL_OPTIONS' -e '^[[:space:]-]*$' <<<"$out" | head -n 1)
  if [ "$rc" -eq 0 ]; then
    ok "claude-byo-spike: $label runs ($out)"
  else
    bad "claude-byo-spike: $label failed (exit $rc)"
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
    ok "claude-byo-spike: espeak-ng has a voice for '$lang'"
  else
    bad "claude-byo-spike: espeak-ng has no voice for '$lang'"
  fi
done

# <env var>|<path that must exist below it>
for e in 'ANDROID_HOME|platforms/android-37.0/android.jar' \
         'GRADLE_RO_DEP_CACHE|modules-2/files-2.1/com.android.tools.build' \
         'VOSK_MODEL_DIR|graph/Gr.fst'; do
  k="${e%%|*}" p="${e#*|}"
  v="${!k:-}"
  if [ -z "$v" ] || [ ! -e "$v/$p" ]; then
    bad "claude-byo-spike: $k ('${v:-<unset>}') does not contain $p"
  elif ( : > "$v/.verify-ro-probe.$$" ) 2>/dev/null; then
    rm -f "$v/.verify-ro-probe.$$"
    bad "claude-byo-spike: $k ($v) is writable - it belongs on the read-only rootfs"
  else
    ok "claude-byo-spike: $k is baked and read-only ($v)"
  fi
done

# Gradle executes aapt2 from its user home, so that one has to be exec-capable
# too. JVM_TMPDIR is covered by the base check of *TMPDIR variables.
probe="${GRADLE_USER_HOME:-/nonexistent}/.verify-exec-probe.$$"
if ( printf '#!/bin/sh\necho exec-ok\n' > "$probe" && chmod +x "$probe" ) 2>/dev/null &&
   [ "$("$probe" 2>/dev/null)" = exec-ok ]; then
  ok "claude-byo-spike: GRADLE_USER_HOME is writable and exec-capable"
else
  bad "claude-byo-spike: GRADLE_USER_HOME ('${GRADLE_USER_HOME:-<unset>}') is not writable or is noexec - builds would fail"
fi
rm -f "$probe" 2>/dev/null

probe="${ANDROID_USER_HOME:-/nonexistent}/.verify-write-probe.$$"
if ( : > "$probe" ) 2>/dev/null; then
  rm -f "$probe"
  ok "claude-byo-spike: ANDROID_USER_HOME is writable"
else
  bad "claude-byo-spike: ANDROID_USER_HOME ('${ANDROID_USER_HOME:-<unset>}') is not writable - the debug signing key cannot be kept"
fi

# Warnings only: the baked cache covers normal builds, and the firewall holds
# the addresses these names had at start, which can go stale.
for url in https://dl.google.com/dl/android/maven2/master-index.xml https://repo.maven.apache.org/maven2/; do
  if curl -sS -o /dev/null --connect-timeout 3 --max-time 5 "$url" 2>/dev/null; then
    ok "claude-byo-spike: ${url#https://} is reachable"
  else
    warn "claude-byo-spike: ${url#https://} is not reachable - only libraries already cached can be used"
  fi
done

verify_finish
