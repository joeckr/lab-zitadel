# Security & Hardened Architecture

`lab-zitadel` is hardened for Talos Linux clusters enforcing the Kubernetes **Pod Security Standards (PSS) `restricted`** profile and unprivileged Proxmox VE LXC hosts out of the box.

---

## Hardened Pod Architecture (Kubernetes PSS `restricted`)

All pods in [`deploy/helm/`](../deploy/helm/) (ZITADEL Core, ZITADEL Login V2, and the embedded `postgres` subchart) comply with the Kubernetes **Pod Security Admission (PSA) `restricted`** profile:

| Security Dimension | Restricted PSS Requirement | Implementation in `lab-zitadel` |
|---|---|---|
| **Workload Execution** | Non-root UID (`runAsNonRoot: true`) | ZITADEL Core (`1000:1000`), Login V2 (`1001:1001`), DHI PostgreSQL (`70:70`, `readOnlyRootFilesystem: true`) |
| **Root Filesystem** | Hardened per workload | `readOnlyRootFilesystem: true` on ZITADEL Core (with `/tmp` `emptyDir`); Login V2 uses writable Next.js app directory (`readOnlyRootFilesystem: false`, documented in [`.trivyignore.yaml`](../.trivyignore.yaml)) |
| **Capabilities** | Must drop `ALL` capabilities | `capabilities.drop: ["ALL"]` on all containers |
| **Privilege Escalation** | Prohibited (`allowPrivilegeEscalation: false`) | Configured on ZITADEL Core, Login V2, and PostgreSQL containers |
| **Seccomp Profile** | `RuntimeDefault` or `Localhost` | `seccompProfile: { type: RuntimeDefault }` on all pods |
| **Service Account Token** | Disabled unless required | `automountServiceAccountToken: false` on ZITADEL Core and Login V2 pods |
| **Port Binding** | Unprivileged (> 1024) | ZITADEL Core `8080`, Login V2 `3000`, PostgreSQL `5432` |
| **Routing & Transport** | Kubernetes Gateway API + `h2c` | `gateway.networking.k8s.io/v1` `HTTPRoute` with `appProtocol: kubernetes.io/h2c` behind Cloudflare Edge TLS |
| **Login V2 Authentication** | Private Key JWT | Auto-generated RSA keypair (`kubernetes.io/tls` Secret, or user-supplied via `login.existingKeySecret`) mounted read-only into Core (`tls.crt`) and Login V2 (`tls.key`) |
| **Secrets Management** | No credentials in Git | Supports `secret.existingSecret`, `postgres.auth.existingSecret`, and External Secrets Operator (ESO) |

---

## IaC Security Scanning (`trivy config`)

Trivy scans `deploy/` in both local `hk check` hooks and GitHub Actions (`.github/workflows/security.yml`). Two explicitly scoped exceptions are documented in [`.trivyignore.yaml`](../.trivyignore.yaml) (loaded via [`trivy.yaml`](../trivy.yaml)):

- **`KSV-0109` on `deploy/helm/templates/configmap.yaml`**: False positive triggered by the boolean flag `ZITADEL_FIRSTINSTANCE_ORG_HUMAN_PASSWORDCHANGEREQUIRED` (not a credential or secret).
- **`KSV-0014` on `deploy/helm/templates/login-deployment.yaml`**: ZITADEL Login V2 runs a Next.js runtime that writes cache and runtime files to its application directory, requiring `readOnlyRootFilesystem: false`.

---

## Proxmox LXC Security Defaults

The OpenTofu configurations in [`deploy/tofu/proxmox/quadlets/`](../deploy/tofu/proxmox/quadlets/) and [`deploy/tofu/proxmox/oci/`](../deploy/tofu/proxmox/oci/) follow least-privilege defaults:

- **Unprivileged Containers**: `unprivileged = true` by default so container UIDs are mapped to unprivileged host UIDs.
- **No Committed Credentials**: Authentication uses `PROXMOX_VE_API_TOKEN` or ESO-injected `proxmox_api_token` rather than storing secrets in `*.tfvars` files (gitignored).
- **Restricted Manifest Permissions**: Rendered Quadlet manifests containing ZITADEL and PostgreSQL secrets are written with `0600` root-only permissions and `no_log: true` in Ansible.

---

## Local Environment & Podman Setup

To ensure containerized applications and Helm charts tested locally run cleanly when deployed to hardened Kubernetes environments, this repository is designed to be used alongside the Podman configuration in [joeckr/dotfiles](https://github.com/joeckr/dotfiles).

The dotfiles repository provides a centralized [`containers.conf`](https://github.com/joeckr/dotfiles/blob/main/containers/containers.conf) (deployed to `~/.config/containers/containers.conf`) that configures Podman to enforce rootless and hardened container runtime restrictions in testing:

| Security Rule | Podman Configuration | Description |
|---|---|---|
| **Random UID (`MustRunAsRange`)** | `userns = "auto"` | Allocates dynamic subordinate UID/GID ranges from `/etc/subuid` and `/etc/subgid`. Containers run unprivileged without mapping host root. |
| **Drop Capabilities** | `default_capabilities = ["NET_BIND_SERVICE"]` | Drops standard root capabilities (`CHOWN`, `DAC_OVERRIDE`, `FOWNER`, `SETUID`, `SETGID`, `SYS_CHROOT`, etc.) and permits only `NET_BIND_SERVICE`. |
| **Disallow Privileged** | `privileged = false` | Disallows privileged container execution by default. |
| **Seccomp Profile** | `seccomp_profile = "/usr/share/containers/seccomp.json"` | Enforces the runtime default seccomp profile (`RuntimeDefault`). |
| **Namespace Isolation** | `cgroupns`, `ipcns`, `pidns`, `utsns = "private"` | Enforces private container namespaces (host namespaces are forbidden in restricted profiles). |

### macOS Podman Machine Integration

On macOS, the dotfiles installer script (`brew/podman.sh`) automates the machine lifecycle:

1. Deploys `containers/containers.conf` to `~/.config/containers/containers.conf` on the host.
2. Initializing `podman machine init` automatically mounts `~/.config/containers` into `/etc/containers` inside the Fedora CoreOS VM.
3. Automatically symlinks `/etc/containers/containers.conf` to the VM user's config (`~core/.config/containers/containers.conf`) and restarts the Podman API service so all container executions immediately enforce these constraints.
