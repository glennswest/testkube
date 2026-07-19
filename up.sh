#!/usr/bin/env bash
# up.sh — provision the testkube VM and install an upstream Kubernetes cluster
# on it, end to end. Idempotent: safe to re-run (Terragrunt reconciles the VM;
# the installer is marker-guarded).
#
# Phase 1  terragrunt apply           → Fedora 42 VM at 192.168.8.70 (testkube1.g8.lo)
# Phase 2  build rspacefs ON the VM    → native F42 binaries (no glibc skew)
# Phase 3  install-all.sh over SSH     → kubeadm K8s + CRI-O + rspacefs + Flannel
# Phase 4  fetch kubeconfig + verify
#
# Prereqs:
#   - PROXMOX_API_TOKEN in the environment (source ./.env — pool-scoped
#     terraform-svc@pve token, never root@pam).
#   - An rspacefs checkout (RSPACEFS_REPO, default ../rspacefs).
#   - terraform + terragrunt installed; ~/.ssh/id_rsa trusted by the PVE node.

set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

HOST="${TESTKUBE_HOST:-testkube1.g8.lo}"
IP="${TESTKUBE_IP:-192.168.8.70}"
SSH_USER="${TESTKUBE_SSH_USER:-fedora}"
RSPACEFS_REPO="${RSPACEFS_REPO:-$(cd "$HERE/../rspacefs" 2>/dev/null && pwd || echo "$HERE/../rspacefs")}"
UNIT="$HERE/deploy/terragrunt/cluster"
SSH_OPTS="-o StrictHostKeyChecking=accept-new -o ConnectTimeout=10"

log() { printf '\033[1;36m[up]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[up:ERROR]\033[0m %s\n' "$*" >&2; exit 1; }

# ── token ────────────────────────────────────────────────────────────────
if [ -z "${PROXMOX_API_TOKEN:-}" ] && [ -f "$HERE/.env" ]; then
  log "sourcing PROXMOX_API_TOKEN from .env"
  set -a; . "$HERE/.env"; set +a
fi
[ -n "${PROXMOX_API_TOKEN:-}" ] || die "PROXMOX_API_TOKEN not set (put it in ./.env, chmod 600)"
case "$PROXMOX_API_TOKEN" in
  root@pam*) die "refusing root@pam token — use the pool-scoped terraform-svc@pve token (see README)";;
esac
[ -d "$RSPACEFS_REPO" ] || die "rspacefs repo not found at $RSPACEFS_REPO (set RSPACEFS_REPO)"

# ── phase 1: provision ───────────────────────────────────────────────────
log "phase 1: terragrunt apply ($UNIT)"
( cd "$UNIT" && terragrunt apply -auto-approve )

log "waiting for SSH on $SSH_USER@$IP (VM boot + cloud-init)"
for _ in $(seq 1 60); do
  if ssh $SSH_OPTS "$SSH_USER@$IP" true 2>/dev/null; then log "SSH up"; break; fi
  sleep 5
done
ssh $SSH_OPTS "$SSH_USER@$IP" true 2>/dev/null || die "VM never became SSH-reachable at $IP"
# Let cloud-init finish so packages/hostname are settled.
ssh $SSH_OPTS "$SSH_USER@$IP" 'command -v cloud-init >/dev/null && sudo cloud-init status --wait || true'

# ── phase 2: build rspacefs ON the VM (native F42, avoids glibc skew) ─────
log "phase 2: staging rspacefs source + building on the VM"
ssh $SSH_OPTS "$SSH_USER@$IP" 'sudo dnf -y install rsync gcc rustup git >/dev/null 2>&1 || sudo dnf -y install rsync gcc git cargo rust'
rsync -az --delete \
  --exclude target --exclude .git \
  -e "ssh $SSH_OPTS" \
  "$RSPACEFS_REPO/" "$SSH_USER@$IP:~/rspacefs/"
ssh $SSH_OPTS "$SSH_USER@$IP" 'bash -lc "
  set -e
  if ! command -v cargo >/dev/null; then rustup-init -y --profile minimal || true; . \$HOME/.cargo/env 2>/dev/null || true; fi
  command -v cargo >/dev/null || { echo cargo-missing; exit 1; }
  cd ~/rspacefs
  cargo build --release -p rspacefs-fuse -p rspacefs-cli
  cp -f target/release/rspacefs-mount target/release/rspacefs tests/k8s/single-node-install/
"'

# ── phase 3: install upstream Kubernetes (Flannel, no Cilium) ────────────
log "phase 3: install-all.sh (upstream kubeadm K8s + CRI-O + rspacefs + Flannel)"
ssh $SSH_OPTS "$SSH_USER@$IP" 'sudo CNI=flannel bash ~/rspacefs/tests/k8s/single-node-install/install-all.sh'

# ── phase 4: kubeconfig + verify ─────────────────────────────────────────
log "phase 4: fetching kubeconfig → $HERE/kubeconfig"
ssh $SSH_OPTS "$SSH_USER@$IP" 'sudo cat /etc/kubernetes/admin.conf' > "$HERE/kubeconfig"
# Point it at the routable IP rather than the VM's internal name.
sed -i.bak "s#server: https://[^:]*:6443#server: https://$IP:6443#" "$HERE/kubeconfig" && rm -f "$HERE/kubeconfig.bak"
chmod 600 "$HERE/kubeconfig"

log "phase 4: verifying"
"$HERE/verify.sh" || die "cluster verification failed"

log "DONE. Cluster is up."
echo "  export KUBECONFIG=$HERE/kubeconfig"
echo "  kubectl get nodes"
echo "  ssh $SSH_USER@$HOST"
