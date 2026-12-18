# Documentation

Detailed documentation for `lab-zitadel` lives in this directory, keeping the root [`README.md`](../README.md) focused on a high-level overview, architecture, and quick start.

## Contents

- [Deployment Methods](deployment.md) — Local Podman Compose, Kubernetes via Helm (`deploy/helm/` with Core + Login V2 + rootless PostgreSQL + Traefik Gateway API `h2c` + Cloudflare Tunnel), Proxmox VE LXC via OpenTofu + Ansible (Helm → Quadlet `.kube`), key configuration values, and post-install setup.
- [GitOps (Flux CD & External Secrets)](gitops.md) — Reconciling ZITADEL on Kubernetes (`HelmRelease`) and Proxmox LXC (`tofu-controller` + Ansible runner) with Flux CD and External Secrets Operator (ESO).
- [Security & Hardened Architecture](security.md) — Kubernetes Pod Security Standards (`restricted`) compliance matrix for ZITADEL Core, Login V2, and `oci-postgres`, Proxmox LXC defaults, and hardened Podman setup.
- [Testing & Validation](testing.md) — End-to-end validation workflow across Compose, Podman Play Kube, live Talos Kubernetes clusters, and OpenTofu.
