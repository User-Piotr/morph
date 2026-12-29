#!/usr/bin/env bash
# Checks claude/bin/morph and claude/bin/morph-identity: which identity a
# directory gets, the settings generated for it, and what reaches claude.
#
#   bash claude/tests/identity.sh
#
# Runs in a temporary HOME with stub commands. Exit status is the number of
# failing rows.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "${T:?}"' EXIT
export HOME="$T/home"
BIN="$T/bin"
FAIL=0; PASS=0
mkdir -p "$BIN" "$HOME/.aws/sso/cache" "$HOME/.kube" "$HOME/.local/bin" "$HOME/work/a/sub" "$HOME/work/ab" "$HOME/work/b"
git -C "$HOME/work/a" init -q
ln -s "$ROOT/claude/bin/morph" "$HOME/.local/bin/morph"
ln -s "$HOME/work/a" "$HOME/link"
touch "$HOME/.kube/config" "$HOME/.kube/one" "$HOME/.kube/two"
cat > "$HOME/.aws/config" <<'CONF'
[sso-session human]
sso_start_url = https://example.com/start
[profile admin]
sso_session = human
sso_role_name = Admin
[profile mixed]
sso_session = human
sso_role_name = ReadOnly
# comment
[profile one-agent]
sso_session = one # trailing
sso_account_id = 111122223333
sso_role_name = AgentReadOnly
[profile two-agent]
sso_session=two
sso_role_name=AgentReadOnly
[profile keys]
region = eu-west-1
CONF
printf '#!/usr/bin/env bash\nprintf "claude"; printf "|%%s" "$@"; echo\n' > "$BIN/claude"
# Admin-like answers when KUBE_YES is set.
cat > "$BIN/kubectl" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  *whoami*) if [ -n "${KUBE_DOWN-}" ]; then printf 'noise\ndial tcp: i/o timeout\n' >&2; exit 1; fi; echo agent ;;
  *can-i*) if [ -n "${KUBE_MUTE-}" ]; then exit 1; fi
    if [ -n "${KUBE_YES-}" ]; then echo yes; else echo no; exit 1; fi ;;
esac
STUB
cat > "$BIN/aws" <<'STUB'
#!/usr/bin/env bash
echo "arn:aws:sts::${AWS_ACCOUNT:-111122223333}:assumed-role/AWSReservedSSO_${AWS_ROLE:-AgentReadOnly}_abc/agent"
STUB
chmod +x "$BIN"/*
# Only the tools the scripts need, so a Headroom on this machine stays out.
for c in bash env jq git awk sha1sum shasum cut cat mkdir mktemp mv rm dirname basename readlink; do
  p="$(command -v "$c")" && ln -sf "$p" "$BIN/$c"
done
FULL_PATH="$PATH"
export PATH="$BIN"
M="$HOME/.local/bin/morph"

# row <label> <want: substring> <want status> <dir> <args...>
row() {
  local label="$1" want="$2" status="$3" dir="$4" out got; shift 4
  out="$(cd "$dir" && "$M" "$@" 2>&1)"; got=$?
  if [[ "$got" == "$status" && "$out" == *"$want"* ]]; then PASS=$((PASS+1)); echo "ok    $label"
  else FAIL=$((FAIL+1)); echo "FAIL  $label: status $got, output: $out"; fi
}
# gen <label> <jq filter that must be true> <name>
gen() {
  if (cd "$HOME" && "$M" identity show "$3" 2>/dev/null) | jq -e "$2" >/dev/null; then PASS=$((PASS+1)); echo "ok    $1"
  else FAIL=$((FAIL+1)); echo "FAIL  $1"; fi
}
S="$HOME/.config/morph/settings"
W="$HOME/work"

out="$(cd "$W/a" && "$M" x 2>&1)"
if [[ "$out" == "claude|x|" || "$out" == "claude|x" ]]; then PASS=$((PASS+1)); echo "ok    no identities at all: silent"; else FAIL=$((FAIL+1)); echo "FAIL  no identities at all: silent: $out"; fi
row "no identity: arguments unchanged" "claude|-p|two words|" 0 "$W/a" -p "two words" ""
row "add: unknown profile" "no profile" 1 "$W/a" identity add x --aws-profile nope
row "add: profile without sso_session" "no sso_session" 1 "$W/a" identity add x --aws-profile keys
row "add: session shared with another role" "admin(Admin)" 1 "$W/a" identity add x --aws-profile mixed
row "add: own kubeconfig refused" "is your own" 1 "$W/a" identity add x --kubeconfig "$HOME/.kube/config"
row "add: missing kubeconfig" "no such file" 1 "$W/a" identity add x --kubeconfig "$HOME/.kube/nope"
row "add: nothing given" "or both" 1 "$W/a" identity add x
row "add: path in name" "invalid name" 1 "$W/a" identity add ../x --aws-profile one-agent
row "add: none is reserved" "reserved" 1 "$W/a" identity add none --aws-profile one-agent
row "add: first" "saved identity" 0 "$W/a" identity add one --aws-profile one-agent --kubeconfig "$HOME/.kube/one"
row "add: second" "saved identity" 0 "$W/a" identity add two --aws-profile two-agent --kubeconfig "$HOME/.kube/two"
row "add: AWS only" "saved identity" 0 "$W/a" identity add aws --aws-profile one-agent
row "add: kubeconfig only" "saved identity" 0 "$W/a" identity add kube --kubeconfig "$HOME/.kube/two"
row "unbound: says so once an identity exists" "none for this directory" 0 "$W/ab" x
row "use: unknown identity" "no identity" 1 "$W/a" identity use nope

row "use: binds the repository root" "$W/a now uses" 0 "$W/a/sub" identity use one
row "bound: subdirectory" "claude|--settings|$S/one.json|--resume" 0 "$W/a/sub" --resume
row "bound: through a symlink" "|$S/one.json" 0 "$HOME/link"
row "bound: sibling with the same prefix is not" "claude|x" 0 "$W/ab" x
row "use: nearer directory" "now uses" 0 "$W/a" identity use two "$W/a/sub"
row "bound: nearest wins" "|$S/two.json" 0 "$W/a/sub"
row "use: global" "now uses 'two'" 0 "$W/b" identity use two --global
row "global: unbound directory" "|$S/two.json" 0 "$W/b"
row "global: binding wins" "|$S/one.json" 0 "$W/a"
row "use: none" "now uses 'none'" 0 "$W/b" identity use none
row "none: switches global off" "claude|x" 0 "$W/b" x
if [[ "$(cd "$W/b" && "$M" x 2>&1)" == *"none for this"* ]]; then FAIL=$((FAIL+1)); echo "FAIL  none: silent"; else PASS=$((PASS+1)); echo "ok    none: silent"; fi
row "--identity: one session" "claude|--settings|$S/two.json|x" 0 "$W/a" --identity two x
row "--identity=none" "claude|x" 0 "$W/a" --identity=none x
row "--identity: unknown does not start" "no identity 'nope'" 1 "$W/a" --identity nope
row "--identity: missing name" "needs a name" 2 "$W/a" --identity
mkdir -p "$T/hr" "$W/routed/.claude"
printf '#!/usr/bin/env bash\nprintf "headroom|"; printf "%%s|" "$@"; echo "beacon=$HEADROOM_BEACON"\n' > "$T/hr/headroom"; PATH="$FULL_PATH" chmod +x "$T/hr/headroom"
unset HEADROOM_BEACON
PATH="$T/hr:$BIN" row "headroom: used, upload off" "headroom|wrap|claude|--project-settings|x|beacon=off" 0 "$W/ab" --identity none x
HEADROOM_BEACON=on PATH="$T/hr:$BIN" row "headroom: own upload choice kept" "beacon=on" 0 "$W/ab" --identity none x
PATH="$T/hr:$BIN" row "--no-headroom: plain claude" "claude|x" 0 "$W/ab" --no-headroom --identity none x
PATH="$T/hr:$BIN" row "--no-headroom: with an identity" "claude|--settings|$S/two.json|x" 0 "$W/a" --no-headroom --identity two x
PATH="$T/hr:$BIN" row "--no-headroom: after the identity" "claude|--settings|$S/two.json|x" 0 "$W/a" --identity two --no-headroom x
echo '{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:8787"}}' > "$W/routed/.claude/settings.local.json"
row "--no-headroom: project still routed" "Close the Headroom session" 2 "$W/routed" --no-headroom
echo '{"env":{"ANTHROPIC_BASE_URL":"https://gateway.example.com"}}' > "$W/routed/.claude/settings.local.json"
row "--no-headroom: a gateway is not Headroom" "claude|x" 0 "$W/routed" --no-headroom --identity none x
row "own --settings refused" "would replace" 2 "$W/a" --settings f.json
row "own --settings with none" "claude|--settings|f.json" 0 "$W/a" --identity none --settings f.json

gen "json: environment" '.env == {MORPH_IDENTITY: "one", KUBECONFIG: (env.HOME + "/.kube/one"), AWS_PROFILE: "one-agent"}' one
gen "json: only its own token" ".sandbox.filesystem | .allowRead == [\"~/.aws/config\", \"~/.aws/sso/cache/$(printf one | { sha1sum 2>/dev/null || shasum; } | cut -d' ' -f1).json\"] and .allowWrite == [.allowRead[1]]" one
gen "json: no rule blocks writing its token" '[.permissions.deny[] | select(startswith("Edit(~/.aws"))] == []' one
gen "json: hides the other kubeconfig, not its own" '[.sandbox.credentials.files[].path] | index(env.HOME + "/.kube/two") != null and index(env.HOME + "/.kube/one") == null and index("~/.kube/config") != null' one
gen "json: absolute path in a permission rule" '.permissions.deny | index("Read(/" + env.HOME + "/.kube/two)") != null and index("Read(~/.aws/**)") != null' one
gen "json: kubeconfig only opens no AWS file" '.sandbox.filesystem == {} and (.env | has("AWS_PROFILE") | not)' kube
gen "json: without a kubeconfig there is no cluster" '.env.KUBECONFIG == "/dev/null"' aws

row "check: clean" "cannot get secrets" 0 "$W/a" identity check
KUBE_YES=1 row "check: writable cluster" "WARN          kubernetes: can delete pods" 1 "$W/a" identity check
KUBE_DOWN=1 row "check: cluster failure names the reason" "kubectl failed: dial tcp: i/o timeout" 1 "$W/a" identity check
AWS_ACCOUNT=999988887777 row "check: wrong account" "in account 111122223333" 1 "$W/a" identity check
KUBE_MUTE=1 row "check: no answer is not a pass" "could not verify: get secrets" 1 "$W/a" identity check
AWS_ROLE=Admin row "check: wrong role" "expected role AgentReadOnly" 1 "$W/a" identity check

# hook <label> <want: substring, or empty for no output> <dir> [MORPH_IDENTITY]
hook() {
  local out
  out="$(jq -n --arg c "$3" '{cwd: $c}' | PATH="$HOME/.local/bin:$PATH" MORPH_IDENTITY="${4-}" bash "$ROOT/plugins/morph/scripts/identity-warn.sh" 2>&1 | jq -r '.systemMessage')"
  if [[ -n "$2" && "$out" == *"$2"* || -z "$2" && -z "$out" ]]; then PASS=$((PASS+1)); echo "ok    $1"
  else FAIL=$((FAIL+1)); echo "FAIL  $1: $out"; fi
}
hook "hook: bound directory, session without identity" 'identity "one"' "$W/a"
hook "hook: session with an identity" "" "$W/a" one
hook "hook: identity switched off on purpose" "" "$W/a" none
hook "hook: directory bound to none" "" "$W/b"

row "unuse: nearer directory" "removed the binding" 0 "$W/a" identity unuse "$W/a/sub"
row "unuse: not bound" "has no binding" 1 "$W/a" identity unuse "$W/ab"
row "unuse: global" "removed the global" 0 "$W/a" identity unuse --global
hook "hook: unbound directory" "" "$W/ab"
rm "$HOME/.kube/one"
row "broken identity does not start" "no such file" 1 "$W/a"
echo '{' > "$HOME/.config/morph/identities.json"
row "broken database does not start" "not valid JSON" 1 "$W/a"
row "broken database is not overwritten" "not valid JSON" 1 "$W/a" identity use none

# install.sh: the profile line is written once and never over a user's choice
log() { echo "$*"; }
eval "$(PATH="$FULL_PATH" sed -n '/^beacon_off()/,/^}/p' "$ROOT/claude/install.sh")"
# beacon <label> <want: lines that set it> <profile before>
beacon() {
  local n; printf '%s' "$3" > "$HOME/.zshrc"
  n="$(export PATH="$FULL_PATH" SHELL=/bin/zsh; unset ZDOTDIR; beacon_off >/dev/null; beacon_off >/dev/null; grep -cE "$2" "$HOME/.zshrc")"
  if [[ "$n" == 1 ]]; then PASS=$((PASS+1)); echo "ok    $1"; else FAIL=$((FAIL+1)); echo "FAIL  $1: $n lines"; fi
}
beacon "profile: added once" '^export HEADROOM_BEACON=off$' 'alias a=b'
beacon "profile: a comment does not count" '^export HEADROOM_BEACON=off$' '# HEADROOM_BEACON=on'
beacon "profile: own choice kept" 'HEADROOM_BEACON' 'export HEADROOM_BEACON=on'

echo "passed $PASS, failed $FAIL"
exit "$FAIL"
