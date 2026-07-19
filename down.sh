#!/usr/bin/env bash
# down.sh — destroy the testkube VM and clean up. Removes the VM, its DHCP
# reservation, AND its DNS records (the module's destroy handles all three).

set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
UNIT="$HERE/deploy/terragrunt/cluster"

log() { printf '\033[1;36m[down]\033[0m %s\n' "$*"; }

if [ -z "${PROXMOX_API_TOKEN:-}" ] && [ -f "$HERE/.env" ]; then
  log "sourcing PROXMOX_API_TOKEN from .env"
  set -a; . "$HERE/.env"; set +a
fi
[ -n "${PROXMOX_API_TOKEN:-}" ] || { echo "PROXMOX_API_TOKEN not set"; exit 1; }

log "terragrunt destroy ($UNIT)"
( cd "$UNIT" && terragrunt destroy -auto-approve )

rm -f "$HERE/kubeconfig"
log "done — VM, DHCP reservation, and DNS records removed."
