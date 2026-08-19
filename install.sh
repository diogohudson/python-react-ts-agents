#!/usr/bin/env bash
set -euo pipefail

# Installs the Marcus Oliveira (djg-30yr) and José Bezerra (jbe-30yr) Claude Code
# subagents into ~/.claude and wires global routing rules into ~/.claude/CLAUDE.md.
# Idempotent: safe to re-run to update.

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$REPO_DIR/agents"
CLAUDE_DIR="${HOME}/.claude"
AGENTS_DIR="${CLAUDE_DIR}/agents"
CLAUDE_MD="${CLAUDE_DIR}/CLAUDE.md"
ROUTING_SRC="$SRC/ROUTING.md"

BEGIN_MARKER="<!-- BEGIN python-react-ts-agents routing (managed by install.sh — do not edit) -->"
END_MARKER="<!-- END python-react-ts-agents routing -->"

echo "==> Installing agents into ${AGENTS_DIR}"
mkdir -p "$AGENTS_DIR"

copy() { # copy a path from SRC into AGENTS_DIR, excluding .DS_Store
  local name="$1"
  rm -rf "${AGENTS_DIR:?}/${name}"
  if [ -d "$SRC/$name" ]; then
    cp -R "$SRC/$name" "$AGENTS_DIR/$name"
  else
    cp "$SRC/$name" "$AGENTS_DIR/$name"
  fi
}

copy "djg-30yr.md"
copy "jbe-30yr.md"
copy "djg-30yr-kb"
copy "jbe-30yr-kb"
find "$AGENTS_DIR" -name '.DS_Store' -delete 2>/dev/null || true

echo "==> Wiring routing rules into ${CLAUDE_MD}"
touch "$CLAUDE_MD"
cp "$CLAUDE_MD" "${CLAUDE_MD}.bak"
echo "    (backup: ${CLAUDE_MD}.bak)"

BLOCK_FILE="$(mktemp)"
trap 'rm -f "$BLOCK_FILE"' EXIT
{
  printf '%s\n' "$BEGIN_MARKER"
  cat "$ROUTING_SRC"
  printf '%s\n' "$END_MARKER"
} > "$BLOCK_FILE"

if grep -qF "$BEGIN_MARKER" "$CLAUDE_MD"; then
  # Replace everything between (and including) the markers, in place.
  awk -v begin="$BEGIN_MARKER" -v end="$END_MARKER" -v blockfile="$BLOCK_FILE" '
    $0 == begin { while ((getline line < blockfile) > 0) print line; close(blockfile); skip = 1; next }
    $0 == end   { skip = 0; next }
    skip != 1   { print }
  ' "$CLAUDE_MD" > "${CLAUDE_MD}.tmp"
  mv "${CLAUDE_MD}.tmp" "$CLAUDE_MD"
  echo "    Updated existing routing block."
else
  # Append with a separating blank line only if the file is non-empty.
  if [ -s "$CLAUDE_MD" ]; then printf '\n' >> "$CLAUDE_MD"; fi
  cat "$BLOCK_FILE" >> "$CLAUDE_MD"
  echo "    Added routing block."
fi

echo "==> Verifying"
fail=0
for p in djg-30yr.md jbe-30yr.md djg-30yr-kb jbe-30yr-kb; do
  if [ ! -e "$AGENTS_DIR/$p" ]; then echo "    MISSING: $AGENTS_DIR/$p"; fail=1; fi
done
count="$(grep -cF "$BEGIN_MARKER" "$CLAUDE_MD" || true)"
if [ "$count" != "1" ]; then echo "    ROUTING MARKER COUNT = $count (expected 1)"; fail=1; fi
if [ "$fail" != "0" ]; then echo "==> FAILED"; exit 1; fi

cat <<EOF

==> Done.
    Agents:  djg-30yr (Marcus Oliveira), jbe-30yr (José Bezerra)
    Routing: ${CLAUDE_MD}
    Restart your Claude Code session to load them.
EOF
