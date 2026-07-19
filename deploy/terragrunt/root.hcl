# Root Terragrunt config for testkube.
# Included by every unit:  include "root" { path = find_in_parent_folders("root.hcl") }
#
# Project boilerplate (Proxmox provider + token wiring) lives here ONCE. Units
# only declare their module `source` and `inputs`. We never copy module .tf —
# units reference the shared, versioned module at
# github.com/glennswest/terraform-modules (always pin ?ref=<tag>).
#
# Same convention as irondirectory/ and rustkube/ deploy/terragrunt.

locals {
  proxmox_endpoint = "https://pve.g8.lo:8006/"
  ssh_private_key  = pathexpand("~/.ssh/id_rsa")
}

# Provider generated into every unit. The token comes from the environment so
# it never lands in code or state:
#   export PROXMOX_API_TOKEN='terraform-svc@pve!<name>=...'
# Source it from a gitignored .env (chmod 600) — the dedicated, pool-scoped
# terraform-svc@pve service token. NEVER root@pam: a root@pam token has no ACL
# boundary and once destroyed a hand-created VM (terraform-modules CLAUDE.md,
# "Incident: 2026-07-08"). This project's token must be ACL-scoped to only the
# terraform-managed pool + the test-lvm-thin / terraform-snippets storages.
generate "provider" {
  path      = "provider.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<-EOF
    provider "proxmox" {
      endpoint  = "${local.proxmox_endpoint}"
      api_token = var.proxmox_api_token
      insecure  = true
      ssh {
        agent       = false
        username    = "root"
        private_key = file("${local.ssh_private_key}")
      }
    }

    variable "proxmox_api_token" {
      type      = string
      sensitive = true
    }
  EOF
}

inputs = {
  proxmox_api_token = get_env("PROXMOX_API_TOKEN")
}
