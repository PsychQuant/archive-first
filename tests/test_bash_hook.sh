#!/bin/bash
# Feeds sample Bash tool calls to the Bash hook in hooks/hooks.json and checks its decision.
# The sample commands are only passed to the hook as text; none of them is executed.
# Run from anywhere: bash tests/test_bash_hook.sh   (needs jq)

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
HOOK=$(jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[0].command' "$ROOT/hooks/hooks.json") || exit 1
[ -n "$HOOK" ] || { echo "no Bash hook found in hooks/hooks.json" >&2; exit 1; }

TMP=$(mktemp -d) || exit 1
trap 'rm -r "$TMP"' EXIT
mkdir "$TMP/home" "$TMP/bin"   # empty HOME: no "disabled" flag file

# POSIX does not define "\n" in a sed replacement: GNU sed writes a newline, BSD sed may write the
# letter n. This stand-in does the latter, so the cases also run without the GNU behaviour.
REAL_SED=$(command -v sed)
cat > "$TMP/bin/sed" <<EOF
#!/bin/sh
exec "$REAL_SED" "\$(printf '%s\n' "\$1" | "$REAL_SED" 's/\\\\n/n/g')"
EOF
chmod +x "$TMP/bin/sed"
if [ "$(echo 'a&&b' | "$TMP/bin/sed" 's/&&/\n/g')" != anb ]; then
  echo "the sed stand-in does not work" >&2; exit 1
fi

PASS=0
FAIL=0

check() { # expected decision, command text
  local shell path out rc got
  for shell in sh bash; do
    for path in "$PATH" "$TMP/bin:$PATH"; do
      out=$(jq -n --arg c "$2" '{tool_input: {command: $c}}' | HOME="$TMP/home" PATH="$path" "$shell" -c "$HOOK" 2>&1)
      rc=$?
      if [ "$rc" -ne 0 ]; then got="exit $rc"
      elif [ -z "$out" ]; then got=allow
      else got=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision' 2>/dev/null) || got="output: $out"
      fi
      if [ "$got" = "$1" ]; then
        PASS=$((PASS + 1))
      else
        FAIL=$((FAIL + 1))
        [ "$path" = "$PATH" ] && path="system sed" || path="sed without \\n"
        printf 'FAIL  want %s, got %s  (%s, %s)  %s\n' "$1" "$got" "$shell" "$path" "$2"
      fi
    done
  done
}

# The whole directory, no trailing slash. 2.1.1 denied these for archived; 2.2.0 let them through.
check deny 'rm -rf ./archived'
check deny 'rm -rf archived'
check deny 'rm -rf "/p/archived"'
check deny "rm -rf '/p/archived'"
check deny 'rm -rf ./archived && ls'
check deny 'mkdir x&&rm -rf ./archived'
check deny 'ls ./x||rm -rf ./archived'
check deny 'rmdir archived'
check deny 'unlink archived'
check deny 'rm -rf "archived"/src'
check deny 'rm -rf archived*'
check deny 'rm -rf {archived,dist}'
check deny '(cd x; rm -rf ./archived)'
check deny 'rm -rf ./archived>/dev/null'
check deny 'bash -c "rm -rf archived"'
check deny 'find ./archived -exec rm -rf {} +'
check deny 'ls -d archived | xargs rm -rf'

# The same for archive, when it comes after the delete word.
check deny 'rm -rf ./archive'
check deny 'rm -rf archive'
check deny 'rm -rf "/p/archive"'
check deny 'rm -rf dist archive build'
check deny 'rm -rf archive*'
check deny 'mkdir x&&rm -rf archive'
check deny 'rmdir archive'
check deny 'git rm -r archive'

# Something inside the directory: 2.2.0 already denied these.
check deny 'rm -rf /tmp/archive/old'
check deny 'rm -rf /tmp/archived/old'
check deny 'rmdir archived/old'
check deny 'unlink archived/file.txt'
check deny 'ls archived/ | xargs rm'
check deny 'find archive/ -exec rm {} +'

# Not a deletion of the directory.
check allow 'ls archived/'
check allow 'cp -r ./archived/src-1 ./restored'
check allow 'mkdir -p ./archived && cp -r src ./archived/src-1'
check allow 'git archive HEAD > a.tar'
check allow 'git archive HEAD > a.tar && rm tmp.txt'
check allow 'git archive HEAD | xargs rm'
check allow 'tar cf archive.tar x; rm x'
check allow 'rm archive.tar'
check allow 'rm archived.txt archived-notes.txt my-archive unarchived.txt'
check allow 'rm tmp.txt; ls archived/'
check allow 'rm tmp.txt && ls ./archived'
check allow 'rm tmp.txt || ls ./archived'
check allow 'rm /tmp/foo && mv bar archived/dest'
check allow 'rm -f ~/.cache/archive-first/disabled'
check allow 'docker run --rm registry.example/archive ls'
check allow 'echo platform archive | xargs rm'
check allow 'gh issue comment 1 --body "platform format for archived items"'

echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
