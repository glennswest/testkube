# Unit: testkube single-node cluster — testkube1.g8.lo
#
# One Fedora 42 VM sized to run an upstream kubeadm Kubernetes control-plane
# (untainted, so pods schedule on it) with CRI-O and rspacefs as the
# containers-storage mount_program. Provisioning is two-phase:
#
#   1. This unit creates the bare F42 VM (built-in cloud-init: hostname,
#      fedora user + SSH key, qemu-guest-agent).
#   2. ../../up.sh runs the upstream K8s installer over SSH (Flannel CNI,
#      no Cilium) — see README.md.
#
# References the shared, versioned proxmox-fedora-vm module (pinned ?ref) —
# no copied .tf. Same convention as irondirectory/ and rustkube/.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "git::ssh://git@github.com/glennswest/terraform-modules.git//modules/proxmox-fedora-vm?ref=v0.3.0"
}

inputs = {
  dns_zone_id        = "9bed60c8-1664-4183-88f9-a1a21b927edc" # g8.lo
  ci_ssh_public_keys = [trimspace(file(pathexpand("~/.ssh/id_rsa.pub")))]
  tags               = ["terraform", "fedora", "testkube", "k8s"]

  # Fedora 42 (kernel 6.11) — the installer's pinned baseline. F43 (6.17) is
  # NOT supported: kube-proxy's iptables wrapper hits a netfilter regression
  # there (independent of the CNI). Staged on the node under local:import.
  fedora_image = "local:import/Fedora-Cloud-Base-Generic-42-1.1.x86_64.qcow2"

  # Dedicated storages matching the terraform-svc token's ACL scope
  # (test-lvm-thin = lvmthin, disks only; cloud-init snippets on the
  # snippets-content terraform-snippets storage). Never the local-lvm/local
  # defaults if anything else lives there — see terraform-modules USAGE.md.
  vm_datastore      = "test-lvm-thin"
  snippet_datastore = "terraform-snippets"

  # vm_id verified free on the live node via ../free-vmid.sh (range 2000-2100);
  # IP .70 and MAC ...00:70 verified absent from DHCP reservations AND the 90
  # MicroDNS records before use. IP is outside the g8 DHCP pool (.100-.200).
  vms = {
    testkube1 = {
      vm_id     = 2011
      mac       = "BC:24:11:08:00:70"
      ip        = "192.168.8.70"
      cores     = 8
      memory    = 16384
      disk_size = 80
    }
  }
}
