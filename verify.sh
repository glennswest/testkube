#!/usr/bin/env bash
# verify.sh — quick health check of the testkube cluster via the local
# kubeconfig. Exit 0 only if the node is Ready and all system pods are Running.

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export KUBECONFIG="${KUBECONFIG:-$HERE/kubeconfig}"

log() { printf '\033[1;36m[verify]\033[0m %s\n' "$*"; }
[ -f "$KUBECONFIG" ] || { echo "no kubeconfig at $KUBECONFIG (run ./up.sh)"; exit 1; }

log "node status"
kubectl get nodes -o wide || exit 1

log "waiting for node Ready (up to 2m)"
kubectl wait --for=condition=Ready node --all --timeout=120s || exit 1

log "system pods"
kubectl get pods -A -o wide

# Every non-Completed pod in kube-system / kube-flannel must be Running.
bad="$(kubectl get pods -A --no-headers 2>/dev/null \
  | awk '$4!="Running" && $4!="Completed" {print}')"
if [ -n "$bad" ]; then
  echo "not-ready pods:"; echo "$bad"; exit 1
fi

log "smoke: run a pod through CRI-O + rspacefs mount_program"
kubectl run testkube-smoke --image=registry.fedoraproject.org/fedora-minimal:latest \
  --restart=Never --command -- /bin/true >/dev/null 2>&1 || true
kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/testkube-smoke --timeout=90s \
  && log "smoke pod Succeeded (image pulled + mounted via rspacefs)" \
  || { echo "smoke pod did not succeed"; kubectl describe pod testkube-smoke | tail -20; exit 1; }
kubectl delete pod testkube-smoke --ignore-not-found >/dev/null 2>&1

log "OK — cluster healthy"
