#!/usr/bin/env bash
set -euo pipefail

root="$HOME/apps/qube-backend"
incoming="${1:?incoming release required}"
release_id="${2:?release ID required}"
service=qube-backend.service

[[ "$(dirname -- "$incoming")" == "$root/releases" ]]
[[ "$(basename -- "$incoming")" =~ ^\.incoming\.[a-zA-Z0-9]+$ ]]
[[ "$release_id" =~ ^[a-f0-9]{40}-[0-9]+-[0-9]+$ ]]

exec 9>"$root/.deploy.lock"
flock -w 120 9
test -r "$root/.env"
systemctl --user show "$service" --property=ExecStart --value |
  grep -F -- "$root/current/dist/main.js" > /dev/null
previous=$(readlink -- "$root/current")
case "$previous" in
  .|releases/*) ;;
  *) echo "Unexpected current release target." >&2; exit 1 ;;
esac
test -s "$root/current/dist/main.js"

release="$root/releases/$release_id"
mkdir -- "$release"
tar -xzf "$incoming/qube-backend.tar.gz" -C "$release" --no-same-owner --no-same-permissions
test -s "$release/dist/main.js"
test -d "$release/node_modules"

activate() {
  ln -s -- "$1" "$incoming/current"
  mv -Tf -- "$incoming/current" "$root/current"
}

healthy() {
  curl --fail --silent --show-error --retry 10 --retry-connrefused \
    --retry-delay 2 --max-time 4 http://127.0.0.1:3000/api/health > /dev/null
}

activate "releases/$release_id"
if systemctl --user restart "$service" && healthy && systemctl --user is-active --quiet "$service"; then
  printf 'Qube release %s is healthy.\n' "$release_id"
  rm -f -- "$incoming/qube-backend.tar.gz" "$incoming/oracle-release.sh"
  rmdir -- "$incoming"
else
  echo "Health check failed. Restoring the previous release." >&2
  activate "$previous"
  systemctl --user restart "$service"
  healthy
  exit 1
fi
