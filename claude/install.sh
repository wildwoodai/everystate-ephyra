#!/usr/bin/env bash
# Install the Claude Code version as personal skills, so the slash commands stay unprefixed
# (/everystate-ephyra, /everystate-ephyra-ios, ...). Existing copies are moved to a dated backup
# folder first, never deleted. Usage: bash claude/install.sh [CLAUDE_CONFIG_DIR, default ~/.claude]
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dest="${1:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}"
stamp="$(date +%Y%m%d-%H%M%S)"
backup="$dest/backups/everystate-ephyra-$stamp"
mkdir -p "$dest/skills" "$dest/agents"

move_aside() {
  if [ -e "$1" ]; then
    mkdir -p "$backup/$2"
    mv "$1" "$backup/$2/"
    echo "backed up $1 -> $backup/$2/"
  fi
}

for skill in "$here"/skills/*/; do
  name="$(basename "$skill")"
  move_aside "$dest/skills/$name" skills
  cp -R "$skill" "$dest/skills/$name"
  echo "installed skill $name"
done
move_aside "$dest/agents/verification-auditor.md" agents
cp "$here/agents/verification-auditor.md" "$dest/agents/verification-auditor.md"
echo "installed agent verification-auditor"
echo "Start a new Claude Code session to load them."
