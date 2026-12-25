#!/usr/bin/env bash
# Installs fleetbox for your user. Safe to re-run. Existing files are never overwritten.
#   ./install.sh            tools into ~/.local/bin, review agents into ~/.claude/agents, a starter config
#   ./install.sh --system   also the machine-wide memory caps (asks for sudo): user slice cap + earlyoom
set -euo pipefail
R=$(cd "$(dirname "$0")" && pwd)
need() { command -v "$1" >/dev/null || echo "  missing: $1 ($2)"; }

echo "== tools → ~/.local/bin"
mkdir -p "$HOME/.local/bin"
for f in "$R"/bin/*; do ln -sfn "$f" "$HOME/.local/bin/$(basename "$f")"; echo "  $(basename "$f")"; done

echo "== review agents → ~/.claude/agents"
mkdir -p "$HOME/.claude/agents"
for f in "$R"/agents/*.md; do
  dst=$HOME/.claude/agents/$(basename "$f")
  if [ -e "$dst" ]; then echo "  kept your $(basename "$f")"; else cp "$f" "$dst"; echo "  $(basename "$f")"; fi
done

mkdir -p "$HOME/.config/fleetbox"
[ -e "$HOME/.config/fleetbox/config" ] || cp "$R/config.example" "$HOME/.config/fleetbox/config"

if [ "${1:-}" = --system ]; then
  echo "== machine-wide memory caps (sudo)"
  sudo install -D -m 644 "$R/systemd/user-slice-memory.conf" /etc/systemd/system/user-.slice.d/50-fleetbox.conf
  sudo systemctl daemon-reload
  if command -v apt-get >/dev/null && ! command -v earlyoom >/dev/null; then sudo apt-get install -y earlyoom; fi
  if command -v earlyoom >/dev/null; then
    sudo install -m 644 "$R/systemd/earlyoom" /etc/default/earlyoom
    sudo systemctl enable --now earlyoom && sudo systemctl restart earlyoom
  fi
  sudo usermod -aG systemd-journal "$USER" || true
fi

echo "== checks"
need systemd-run "systemd with cgroups v2: Linux only"
need flock "util-linux"
need git "git"
need node "for shots"
need gh "optional: PR state in ticket ls"
[ -f /sys/fs/cgroup/cgroup.controllers ] || echo "  cgroups v2 not mounted: heavy/light caps will not work"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "  add ~/.local/bin to your PATH";; esac

cat <<EOT

Done. Last step: give your agents the rules in $R/rules/AGENTS.md
  Claude Code:  add the line  @$R/rules/AGENTS.md  to ~/.claude/CLAUDE.md
  Codex and other AGENTS.md readers: paste it into ~/.codex/AGENTS.md or your repo's AGENTS.md
  Gemini CLI:   paste it into ~/.gemini/GEMINI.md;  Cursor, Aider, others: your tool's rules file

Then start each agent with:  capped <agent>   (capped claude, capped codex, capped gemini ...)
EOT
