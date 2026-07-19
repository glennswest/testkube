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

# Every pod must be Running/Completed AND fully Ready (READY column a==b).
# Checking only STATUS misses the CoreDNS-stranded case (rspacefs#31): a pod
# can be Running but 0/1 Ready with cluster DNS dead while the node is Ready.
bad="$(kubectl get pods -A --no-headers 2>/dev/null | awk '
  $4!="Running" && $4!="Completed" { print; next }
  { split($3, r, "/"); if (r[1]!=r[2]) print }')"
if [ -n "$bad" ]; then
  echo "not-ready pods:"; echo "$bad"; exit 1
fi

log "cluster DNS resolves (a Service name)"
# The leading `sleep 1` matters: with `--rm -i` and no TTY, kubectl can miss
# stdout when the container exits before the attach completes (fast-exit
# race) — a false negative even though DNS is fine. The sleep lets attach
# connect; capturing to a var avoids pipeline short-circuit surprises.
dns_out="$(kubectl run tk-dns --image=registry.fedoraproject.org/fedora-minimal:latest \
  --restart=Never --rm -i --command --timeout=90s -- \
  /bin/sh -c 'sleep 1; getent hosts kubernetes.default.svc.cluster.local >/dev/null && echo DNS_OK || echo DNS_FAIL' 2>/dev/null)"
if echo "$dns_out" | grep -q DNS_OK; then
  log "cluster DNS OK"
else
  echo "cluster DNS did not resolve (output: $dns_out)"; exit 1
fi

log "smoke: run a pod through CRI-O + rspacefs mount_program"
kubectl run testkube-smoke --image=registry.fedoraproject.org/fedora-minimal:latest \
  --restart=Never --command -- /bin/true >/dev/null 2>&1 || true
kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/testkube-smoke --timeout=90s \
  && log "smoke pod Succeeded (image pulled + mounted via rspacefs)" \
  || { echo "smoke pod did not succeed"; kubectl describe pod testkube-smoke | tail -20; exit 1; }
kubectl delete pod testkube-smoke --ignore-not-found >/dev/null 2>&1

log "OK — cluster healthy"
