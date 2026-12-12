#!/bin/sh
# Omni: reach the computer that runs your Omni Agent from anywhere (self-setup path).
# Omni's hosted copy of connect.sh from Hermes HQ by Charles McDowell (github.com/mrcharlesiv/hermes-hq, MIT License,
# Copyright (c) 2026 Charles McDowell). Changes: Omni wording and this file's own address. The setup program it downloads
# (connect/) still comes from that project. Clients of Omni don't need this: their agent is set up for them, and
# they use Sign in with Omni (https://www.omniaiagency.co/support).
#
#   curl -fsSL https://raw.githubusercontent.com/kaisuupgrades-ship-it/omni-hq-app/main/connect.sh | sh
#   curl -fsSL https://raw.githubusercontent.com/kaisuupgrades-ship-it/omni-hq-app/main/connect.sh | sh -s -- off
#   curl -fsSL https://raw.githubusercontent.com/kaisuupgrades-ship-it/omni-hq-app/main/connect.sh | sh -s -- --private
#     (the address only on your own Tailscale network, never on the internet; your phone needs Tailscale)
#   (also: status, --dry-run, --public, --no-systemd)
#
# Downloads connect/ into ~/.config/hermes-hq-edge/connect and runs it with Node (the Node Hermes ships is fine).
# A setup from before the rename (~/.config/dispatch-edge, com.dispatch.edge) is moved over by hermes-hq-connect.
# Source of truth: hermes-ios gateway-edge/ (this file, hermes-hq-connect.mjs, hermes-hq-edge.mjs, qr.mjs), and
# hermes-ios desktop-plugin/hermes-hq-theme/plugin.js, published as connect/hermes-hq-theme.js.
set -eu
SOURCE="https://raw.githubusercontent.com/mrcharlesiv/hermes-hq/main/connect"
DIR="$HOME/.config/hermes-hq-edge/connect"

usable() { [ -n "$1" ] && [ -x "$1" ] && "$1" -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 20 ? 0 : 1)' 2>/dev/null; }
NODE="$(command -v node 2>/dev/null || true)"
usable "$NODE" || NODE="$(ls -d "$HOME"/.hermes/tools/node-*/bin/node 2>/dev/null | tail -1 || true)"
if ! usable "$NODE"; then
  echo "Omni needs Node.js 20 or newer, which your Omni Agent normally includes. Help: https://www.omniaiagency.co/support"
  exit 1
fi

mkdir -p "$DIR"
chmod 700 "$HOME/.config/hermes-hq-edge" "$DIR" 2>/dev/null || true
for file in hermes-hq-connect.mjs hermes-hq-edge.mjs qr.mjs; do
  curl -fsSL "$SOURCE/$file" -o "$DIR/$file.tmp"
  mv "$DIR/$file.tmp" "$DIR/$file"
done
# The Hermes HQ theme for desktop Hermes: optional, so a failed download never stops the setup.
if curl -fsSL "$SOURCE/hermes-hq-theme.js" -o "$DIR/hermes-hq-theme.js.tmp" 2>/dev/null; then
  mv "$DIR/hermes-hq-theme.js.tmp" "$DIR/hermes-hq-theme.js"
else
  rm -f "$DIR/hermes-hq-theme.js.tmp"
fi

# Piped into sh, stdin is the script: give the sign-in steps the terminal back when there is one.
if (exec </dev/tty) 2>/dev/null; then exec "$NODE" "$DIR/hermes-hq-connect.mjs" "$@" </dev/tty; fi
exec "$NODE" "$DIR/hermes-hq-connect.mjs" "$@"
