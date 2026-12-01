#!/bin/bash
set -u

PLUGIN_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
TREE="$PLUGIN_DIR/tests/structure/fixtures/zensu-cli-tree.txt"
RECORDER="$PLUGIN_DIR/tests/structure/fixtures/record-zensu-cli-tree.sh"
WORDS_LIB="$PLUGIN_DIR/hooks/lib/zensu-cli-words-v1.js"
source "$PLUGIN_DIR/hooks/lib/zensu-mcp-tools.sh"
source "$PLUGIN_DIR/hooks/lib/zensu-cli-map.sh"

NEUTRAL_LEAVES="auth login
auth logout
auth status
completion bash
completion fish
completion powershell
completion zsh
help"

PASS=0; FAIL=0
check() {
  local label="$1" cond="$2"
  if [ "$cond" = "PASS" ]; then echo "  PASS  $label"; PASS=$((PASS+1));
  else echo "  FAIL  $label"; FAIL=$((FAIL+1)); fi
}

GATE_SETS="$(node -e '
  const words = require(process.argv[1]);
  const out = [];
  for (const [alias, noun] of Object.entries(words.NOUN_ALIASES)) if (words.commandNoun(alias) === noun) out.push("alias " + alias + " " + noun);
  for (const word of [...words.NOUNS, ...Object.keys(words.NOUN_ALIASES)]) if (words.commandNoun(word)) out.push("noun " + word);
  for (const leaf of Object.keys(words.LEAVES || {})) if (words.commandNoun(leaf) === leaf && words.isLeaf(leaf)) out.push("leaf " + leaf);
  for (const [noun, verbs] of Object.entries(words.GROUPS)) {
    for (const verb of [...verbs, ...Object.keys(words.VERB_ALIASES[noun] || {})]) if (words.isGroup(noun, verb)) out.push("group " + noun + " " + verb);
  }
  process.stdout.write(out.join("\n"));
' "$WORDS_LIB" 2>/dev/null)"
GATE_STATUS=$?

gate_has() { printf '%s\n' "$GATE_SETS" | grep -qxF -- "$1"; }
neutral_leaf() { printf '%s\n' "$NEUTRAL_LEAVES" | grep -qxF -- "$1"; }

group_neutral() {
  local tree="$1" g="$2" line found=no
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    neutral_leaf "${line#leaf }" || return 1
    found=yes
  done <<EOF
$(grep -E "^leaf $g( |\$)" "$tree")
EOF
  [ "$found" = yes ]
}

leaf_scan() {
  local g="${1:-}" v="${2:-}" s="${3:-}"
  [ "$#" -gt 0 ] || { echo "unreadable-line leaf"; return 0; }
  neutral_leaf "$*" && return 0
  if [ "$#" -eq 1 ]; then
    gate_has "leaf $g" || { echo "leaf-not-parsed $g"; return 0; }
    [ -n "$(zensu_cli_to_tool "$g" "")" ] || echo "unmapped $g"
    return 0
  fi
  gate_has "leaf $g" && { echo "leaf-gained-subcommand $*"; return 0; }
  gate_has "noun $g" || echo "group-not-parsed $g"
  [ "$#" -le 3 ] || { echo "leaf-too-deep $*"; return 0; }
  [ -n "$(zensu_cli_to_tool "$g" "$v" "$s")" ] || echo "unmapped $*"
  [ -z "$s" ] || gate_has "group $g $v" || echo "group-not-in-GROUPS $g $v"
}

alias_scan() {
  local tree="$1" g="${2:-}" v line sub
  shift
  group_neutral "$tree" "$g" && return 0
  case "$#" in
    (2)
      gate_has "alias $2 $g" || echo "alias-not-in-NOUN_ALIASES $2 $g"
      gate_has "noun $2" || echo "alias-not-parsed $2"
      ;;
    (3)
      v="$2"
      while IFS= read -r line; do
        sub="$(printf '%s\n' "$line" | awk '{ print $4 }')"
        [ "$(zensu_cli_to_tool "$g" "$v" "$sub")" = "$(zensu_cli_to_tool "$g" "$3" "$sub")" ] || echo "verb-alias-unmapped $g $3${sub:+ $sub}"
      done <<EOF
$(grep -E "^leaf $g $v( |\$)" "$tree")
EOF
      if gate_has "group $g $v"; then gate_has "group $g $3" || echo "alias-not-in-VERB_ALIASES $g $3"; fi
      ;;
    (4)
      [ "$(zensu_cli_to_tool "$g" "$2" "$3")" = "$(zensu_cli_to_tool "$g" "$2" "$4")" ] || echo "verb-alias-unmapped $g $2 $4"
      ;;
    (*) echo "alias-too-deep $*" ;;
  esac
}

drift_scan() {
  local tree="$1" line kind
  set -f
  while IFS= read -r line; do
    set -- $line
    kind="${1:-}"
    [ "$#" -gt 0 ] && shift
    case "$kind" in
      (version|'') ;;
      (leaf) leaf_scan "$@" ;;
      (alias) alias_scan "$tree" "$@" ;;
      (*) echo "unreadable-line $line" ;;
    esac
  done < "$tree"
  set +f
}

version_newer() {
  node -e '
    const parse = (v) => (/^[0-9]+[.][0-9]+[.][0-9]+$/.test(v) ? v.split(".").map(Number) : null);
    const a = parse(process.argv[1]), b = parse(process.argv[2]);
    if (!a || !b) process.exit(2);
    for (let i = 0; i < 3; i += 1) if (a[i] !== b[i]) process.exit(a[i] > b[i] ? 0 : 1);
    process.exit(1);
  ' "$1" "$2" 2>/dev/null
}

installed_drift() {
  local bin="$1" tree status
  tree="$(mktemp -t zensu-cli-tree-installed-XXXXXX)" || return 2
  bash "$RECORDER" "$bin" > "$tree" 2>/dev/null
  status=$?
  [ "$status" -eq 0 ] && drift_scan "$tree" | awk '!seen[$0]++'
  rm -f "$tree"
  return "$status"
}

[ "$GATE_STATUS" -eq 0 ] && gate_has "noun features" && gate_has "noun ci" && gate_has "alias sec security" && gate_has "group work policy" && gate_has "leaf update" \
  && check "Z0 the gate's NOUNS, NOUN_ALIASES, VERB_ALIASES, GROUPS and LEAVES tables are read through hooks/lib/zensu-cli-words-v1.js" PASS \
  || check "Z0 the gate's word tables could not be read through hooks/lib/zensu-cli-words-v1.js (status $GATE_STATUS)" FAIL

TREE_VERSION="$(sed -n 's/^version //p' "$TREE" 2>/dev/null | head -n 1)"
TREE_LEAVES="$(grep -c '^leaf ' "$TREE" 2>/dev/null)"
if [ -n "$TREE_VERSION" ] && [ "${TREE_LEAVES:-0}" -ge 100 ]; then
  check "Z1 the recorded command tree names zensu-cli $TREE_VERSION and holds $TREE_LEAVES leaves" PASS
else
  check "Z1 the recorded command tree is missing or too small (version '$TREE_VERSION', ${TREE_LEAVES:-0} leaves)" FAIL
fi

DRIFT="$(drift_scan "$TREE" | awk '!seen[$0]++')"
if [ -z "$DRIFT" ]; then
  check "Z2 every leaf, group alias and verb alias of zensu-cli $TREE_VERSION outside the explicit neutral allowlist is mapped, parsed and grouped the way the gate reads it" PASS
else
  printf '%s\n' "$DRIFT" | sed 's/^/      /'
  check "Z2 the gate drifts from the recorded command tree of zensu-cli $TREE_VERSION; map each new leaf in hooks/lib/zensu-cli-map.sh and classify its tool in hooks/lib/zensu-mcp-tools.sh as a read, a mutation, a credential print (ZENSU_CREDENTIAL_TOOL_NAMES, neither read nor mutation) or a CI upload (ZENSU_CI_UPLOAD_TOOL_NAMES, a mutation no skill window passes), add each new noun, alias, group or top-level leaf to hooks/lib/zensu-cli-words-v1.js, or list a command that touches no Zensu state and prints no credential in NEUTRAL_LEAVES here" FAIL
fi

stale_scan() {
  local allow="$1" tree="$2" path
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    grep -qxF "leaf $path" "$tree" || printf "'%s' is no leaf of the tree;\n" "$path"
    set -f
    set -- $path
    set +f
    [ -z "$(zensu_cli_to_tool "$@")" ] || printf "'%s' maps to '%s';\n" "$path" "$(zensu_cli_to_tool "$@")"
  done <<EOF
$allow
EOF
}

STALE="$(stale_scan "$NEUTRAL_LEAVES" "$TREE" | tr '\n' ' ')"
if [ -z "$STALE" ]; then
  check "Z3 every entry of the neutral allowlist is a leaf of the recorded tree and maps to nothing" PASS
else
  check "Z3 the neutral allowlist is stale: $STALE drop the entry or its map arm" FAIL
fi

PLANTED_STALE="$(stale_scan "$(printf '%s\n' 'auth login' 'auth token' 'completion elvish')" "$TREE")"
PLANTED_WANT="$(printf '%s\n' "'auth token' maps to 'print_auth_token';" "'completion elvish' is no leaf of the tree;")"
if [ "$PLANTED_STALE" = "$PLANTED_WANT" ]; then
  check "Z3b the allowlist scan names an entry that maps to a tool and an entry the tree does not hold, and keeps a real neutral leaf quiet" PASS
else
  printf '%s\n' "$PLANTED_STALE" | sed 's/^/      got: /'
  check "Z3b the allowlist scan misread a planted stale allowlist" FAIL
fi

FIX="$(mktemp -t zensu-cli-tree-XXXXXX)"
cat > "$FIX" <<'TREE'
version 9.9.9
leaf features create
leaf features teleport
leaf wiki snapshots take
alias features feat
alias work policy pol
leaf work policy get
leaf meta scaffold-agent
leaf auth login
leaf auth whoami
alias auth au
leaf completion bash
alias completion comp
leaf help
leaf update
leaf update channel
leaf doctor
leaf newgroup run
TREE
GOT="$(drift_scan "$FIX" | LC_ALL=C sort)"
WANT="$(printf '%s\n' 'alias-not-in-NOUN_ALIASES au auth' 'alias-not-in-NOUN_ALIASES feat features' 'alias-not-in-VERB_ALIASES work pol' 'alias-not-parsed au' 'alias-not-parsed feat' 'group-not-in-GROUPS wiki snapshots' 'group-not-parsed newgroup' 'leaf-gained-subcommand update channel' 'leaf-not-parsed doctor' 'unmapped auth whoami' 'unmapped features teleport' 'unmapped newgroup run' 'unmapped wiki snapshots take' 'verb-alias-unmapped work pol get' | LC_ALL=C sort)"
rm -f "$FIX"
if [ "$GOT" = "$WANT" ]; then
  check "Z4 a tree with an unmapped leaf, a new command group, an unread group, an unknown alias of a gated group, an unread verb alias, a new auth verb, a subcommand under the update leaf and an unread top-level leaf fails and names each one, while the allowlisted leaves and the alias of an all-neutral group stay quiet" PASS
else
  printf '%s\n' "$GOT" | sed 's/^/      got: /'
  check "Z4 the drift scan did not name exactly the planted drift" FAIL
fi

LOCAL_ZENSU="$(command -v zensu 2>/dev/null || true)"
case "$LOCAL_ZENSU" in
  (/*) LOCAL_VERSION="$(ZENSU_NO_UPDATE_CHECK=1 "$LOCAL_ZENSU" --version 2>/dev/null </dev/null | awk 'NR == 1 { print $2 }')" ;;
  (*) LOCAL_VERSION="" ;;
esac
if [ -n "$LOCAL_VERSION" ] && [ "$LOCAL_VERSION" = "$TREE_VERSION" ]; then
  if [ "$(bash "$RECORDER" "$LOCAL_ZENSU" 2>/dev/null)" = "$(cat "$TREE")" ]; then
    check "Z5 the recorder reproduces the recorded tree from the installed zensu-cli $LOCAL_VERSION" PASS
  else
    check "Z5 the recorded tree differs from what the recorder prints for zensu-cli $LOCAL_VERSION; re-record it with tests/structure/fixtures/record-zensu-cli-tree.sh" FAIL
  fi
else
  echo "  SKIP  Z5 no installed zensu-cli $TREE_VERSION to re-record from (found '${LOCAL_VERSION:-none}')"
fi

if [ -n "$LOCAL_VERSION" ] && [ -n "$TREE_VERSION" ] && version_newer "$LOCAL_VERSION" "$TREE_VERSION"; then
  if LOCAL_DRIFT="$(installed_drift "$LOCAL_ZENSU")"; then
    if [ -z "$LOCAL_DRIFT" ]; then
      check "Z6 every command of the installed zensu-cli $LOCAL_VERSION, newer than the recorded $TREE_VERSION, is mapped, parsed and grouped the way the gate reads it or on the neutral allowlist" PASS
    else
      printf '%s\n' "$LOCAL_DRIFT" | sed 's/^/      /'
      check "Z6 the installed zensu-cli $LOCAL_VERSION, newer than the recorded $TREE_VERSION, has commands the gate does not classify; classify each one and re-record the tree from that release" FAIL
    fi
  else
    check "Z6 the recorder could not read the installed zensu-cli $LOCAL_VERSION" FAIL
  fi
else
  echo "  SKIP  Z6 no installed zensu-cli newer than the recorded $TREE_VERSION (found '${LOCAL_VERSION:-none}')"
fi

FAKE_DIR="$(mktemp -d -t zensu-fake-cli-XXXXXX)"
cat > "$FAKE_DIR/zensu" <<'FAKE'
#!/bin/bash
case "$*" in
  ("--version") echo "zensu 9.9.9 (commit fake, built 2026-01-01T00:00:00Z)" ;;
  ("--help") printf 'Usage:\n  zensu [command]\n\nAvailable Commands:\n  features    Manage features\n  help        Help about any command\n  teleport    Move a product\n\nFlags:\n  -h, --help   help for zensu\n' ;;
  ("features --help") printf 'Usage:\n  zensu features [command]\n\nAliases:\n  features, feature\n\nAvailable Commands:\n  beam        Beam a feature\n  get         Show a feature\n\nFlags:\n  -h, --help   help for features\n' ;;
  (*) printf 'Usage:\n  zensu %s\n\nFlags:\n  -h, --help   help\n' "$*" ;;
esac
FAKE
chmod +x "$FAKE_DIR/zensu"
FAKE_GOT="$(installed_drift "$FAKE_DIR/zensu")"
FAKE_STATUS=$?
FAKE_GOT="$(printf '%s\n' "$FAKE_GOT" | sed '/^$/d' | LC_ALL=C sort)"
rm -rf "$FAKE_DIR"
FAKE_WANT="$(printf '%s\n' 'leaf-not-parsed teleport' 'unmapped features beam' | LC_ALL=C sort)"
if [ "$FAKE_GOT" = "$FAKE_WANT" ] \
   && version_newer 9.9.9 0.23.0 && version_newer 0.23.10 0.23.9 && version_newer 1.0.0 0.99.99 \
   && ! version_newer 0.23.0 0.23.0 && ! version_newer 0.22.9 0.23.0 && ! version_newer dev 0.23.0 && ! version_newer 0.24.0-rc.1 0.23.0; then
  check "Z6b a newer CLI whose tree adds an unclassified command and an unread top-level command makes the installed-CLI scan name both, and only a newer plain release version counts as newer" PASS
else
  printf '%s\n' "$FAKE_GOT" | sed 's/^/      got: /'
  check "Z6b the installed-CLI scan or the version comparison misread a planted newer CLI (status $FAKE_STATUS)" FAIL
fi

echo "----"
echo "test-zensu-cli-map-drift: $PASS PASS / $FAIL FAIL"
[ "$FAIL" -eq 0 ]
