# testkube

**One command to stand up a disposable, upstream Kubernetes cluster on the g8
Proxmox — for testing [rspacefs](https://github.com/glennswest/rspacefs).**

`./up.sh` provisions a Fedora VM with Terragrunt and installs an **upstream
kubeadm Kubernetes** cluster on it (CRI-O + rspacefs as the containers-storage
`mount_program`, **Flannel** CNI). `./down.sh` tears it all down — VM, DHCP
reservation, and DNS records. Reusable: destroy and recreate at will.

This is deliberately *plain vanilla* Kubernetes — not rustkube (the Rust control
plane), and no Cilium. Get the boring path working and debuggable first; unify
with the fancier stack later.

## What it builds

| | |
|---|---|
| VM | `testkube1.g8.lo` — Fedora 42, 8 vCPU / 16 GB / 80 GB, IP `192.168.8.70` |
| Kubernetes | upstream, via `kubeadm` (v1.32), control-plane untainted (pods schedule on it) |
| Runtime | CRI-O 1.32 with **rspacefs-mount** as the `mount_program` — every image pull lands as rspacefs lowerdirs |
| CNI | Flannel (no Cilium) |

The Kubernetes install itself is rspacefs's proven, idempotent installer
(`tests/k8s/single-node-install/`); testkube provisions the VM and drives that
installer end to end.

### Why Fedora 42, not 43

The installer pins **Fedora 42 (kernel 6.11)**. On Fedora 43 (6.17) `kube-proxy`'s
iptables wrapper hits a netfilter regression and the cluster never converges —
this is independent of the CNI, so dropping Cilium does not avoid it. The F42
cloud image is staged on the Proxmox node under `local:import/`.

## Prerequisites

- **`terraform` + `terragrunt`** — `brew install hashicorp/tap/terraform terragrunt`
- **Proxmox token** in `./.env` (gitignored, `chmod 600`) — the dedicated,
  **pool-scoped `terraform-svc@pve`** token. **Never `root@pam`** (it has no ACL
  boundary and once destroyed a hand-created VM — see terraform-modules
  CLAUDE.md, "Incident: 2026-07-08"). The token must be ACL-scoped to the
  `terraform-managed` pool + the `test-lvm-thin` / `terraform-snippets` storages.
  ```sh
  echo "PROXMOX_API_TOKEN='terraform-svc@pve!testkube=...'" > .env && chmod 600 .env
  ```
- **`~/.ssh/id_rsa`** trusted by the Proxmox node's `root` (the provider SSHes in
  to import the disk) and its `.pub` is injected into the VM's `fedora` user.
- An **rspacefs checkout** next door (`../rspacefs`, or set `RSPACEFS_REPO`).

## Use

```sh
./up.sh        # provision VM + install upstream K8s, end to end (idempotent)
export KUBECONFIG=$PWD/kubeconfig
kubectl get nodes
./verify.sh    # node Ready + system pods Running + a smoke pod through rspacefs
./down.sh      # destroy everything (VM + DHCP reservation + DNS records)
```

`up.sh` is idempotent — re-run it after a change; Terragrunt reconciles the VM
and the installer is marker-guarded. rspacefs is built **on the VM** (native
F42) so there's no glibc skew from the F43 build host.

## Testing rspacefs on it

Once up, drive rspacefs's own K8s workloads against the cluster:

```sh
export KUBECONFIG=$PWD/kubeconfig
../rspacefs/tests/k8s/workloads/beatup.sh              # ~200 short-lived pods, 50 images
../rspacefs/tests/k8s/workloads/bench-startup.sh       # container-start latency CSV
../rspacefs/tests/k8s/workloads/deep-layers/build-set.sh 150   # 150-layer image kernel overlay can't mount
```

## How it's wired

```
deploy/terragrunt/
  root.hcl                 # Proxmox provider + token wiring (from PROXMOX_API_TOKEN), once
  free-vmid.sh             # canonical live-VMID allocator (queries qm list, lock-protected)
  cluster/terragrunt.hcl   # the VM unit: F42 image, sizing, network — consumes the shared
                           #   proxmox-fedora-vm module pinned ?ref=v0.3.0 (never copies .tf)
up.sh / verify.sh / down.sh
```

The VM module lives in the shared, versioned
[`terraform-modules`](https://github.com/glennswest/terraform-modules)
(`modules/proxmox-fedora-vm`), consumed by tag — the same convention
irondirectory and rustkube use.

### Picking a VM slot (collision-safe)

`vm_id`, `ip`, and `mac` must each be free. Before changing them:

- **vm_id** — `deploy/terragrunt/free-vmid.sh` (range 2000–2100; queries live
  `qm list`, lock-protected). Never pattern-guess "next free" — that's the exact
  mistake that destroyed a VM once.
- **ip / mac** — must be absent from **both** the DHCP reservations
  (`curl $MICRODNS/api/v1/dhcp/reservations`) **and** the DNS records, and the IP
  must be outside the g8 DHCP pool (`.100–.200`). The current unit uses the
  verified-free `192.168.8.70` / `BC:24:11:08:00:70`.

## Related

- [rspacefs](https://github.com/glennswest/rspacefs) — the layered FUSE filesystem under test; supplies the K8s installer and workloads.
- [terraform-modules](https://github.com/glennswest/terraform-modules) — the shared `proxmox-fedora-vm` module this consumes.
- irondirectory / rustkube — sibling consumers of the same module + Terragrunt convention.

## License

MIT — see [LICENSE](LICENSE).
