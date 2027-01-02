#!/bin/sh
# Installs TitanDeck for the cart on a Raspberry Pi, or updates it. Safe to
# run again; the pairing, keys and settings stay. Run as: sudo ./install.sh
set -eu

[ "$(id -u)" = 0 ] || { echo "Run it with sudo: sudo ./install.sh" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
to=/opt/titandeck-pi

node_ok() { command -v node >/dev/null && node -e 'process.exit(parseInt(process.versions.node) >= 20 ? 0 : 1)'; }
if ! node_ok; then
  echo "Installing Node.js..."
  apt-get update
  apt-get install -y nodejs
  node_ok || { echo "This needs Node.js 20 or later: use Raspberry Pi OS Trixie or newer." >&2; exit 1; }
fi

# Put together beside the old one, then swapped, so a failed copy changes nothing.
rm -rf "$to.new"
mkdir -p "$to.new"
cp -R "$here/server.js" "$here/package.json" "$here/src" "$here/public" "$to.new/"
chown -R root:root "$to.new"
chmod -R u=rwX,go=rX "$to.new"
if systemctl is-active --quiet titandeck-pi; then systemctl stop titandeck-pi; fi
rm -rf "$to"
mv "$to.new" "$to"

install -m 644 "$here/titandeck-pi.service" /etc/systemd/system/titandeck-pi.service
systemctl daemon-reload
systemctl enable titandeck-pi
systemctl restart titandeck-pi

tries=0
until node -e 'fetch("http://127.0.0.1:4440/api/state").then(() => process.exit(0), () => process.exit(1))'; do
  tries=$((tries + 1))
  [ "$tries" -lt 10 ] || { echo "It's installed but didn't start. See: journalctl -u titandeck-pi" >&2; exit 1; }
  sleep 1
done
echo "TitanDeck is running: http://127.0.0.1:4440/ on this Pi."
