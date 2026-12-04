# lab-zitadel

A hardened, self-contained Helm chart, OpenTofu Proxmox LXC module, and local lab environment for deploying [ZITADEL](https://zitadel.com/) across local container runtimes, **Talos Linux Kubernetes** (enforcing the `restricted` Pod Security Standard with **Cloudflare Tunnel**, **Traefik Kubernetes Gateway** `h2c`, **Longhorn**, and [`joeckr/oci-postgres`](https://github.com/joeckr/oci-postgres)), and **Proxmox VE LXC** via Podman Quadlet.

> [!IMPORTANT]
> **Update the Hostname & Domain for Your Environment**
> The default configuration in [`deploy/helm/values.yaml`](deploy/helm/values.yaml) uses **`zitadel.joeckr.dev`**. Override `zitadel.externalDomain` and `httpRoute.hostnames` (plus `httpRoute.parentRefs` if your Traefik Gateway uses a different name or namespace) before deploying.

---

## Architecture

```text
Internet
   │
   ▼
Cloudflare Edge (TLS termination + HTTP/2 / gRPC)
   │
   ▼
Cloudflare Tunnel (cloudflared, http2Origin: true)
   │  forwards zitadel.joeckr.dev
   ▼
Traefik Kubernetes Gateway (Gateway API)
   │  HTTPRoute (zitadel.joeckr.dev)
   ├── /ui/v2/login ──▶ ZITADEL Login V2 Service (:3000) ──▶ Login V2 Pod (Next.js)
   │                                                               │
   ▼  / (h2c / HTTP/2)                                             │ HTTP (Private Key JWT)
ZITADEL Service (:8080, appProtocol: kubernetes.io/h2c) ◀──────────┘
   │
   ▼
ZITADEL Core Pod (start-from-init)
   │  PostgreSQL (:5432)
   ▼
PostgreSQL Service (zitadel-pg:5432) ──▶ Rootless PostgreSQL Pod (Longhorn PVC)
```

---

## Features

- **Multi-Target Deployments (`deploy/`)**:
  - **Helm Chart (`deploy/helm/`)**: Single source of truth for the ZITADEL workload — deploys **ZITADEL v4 Core** (`ghcr.io/zitadel/zitadel:v4.21.0`, `start-from-init --masterkeyFromEnv --tlsMode external`), **Login V2 UI** (`ghcr.io/zitadel/zitadel-login:v4.21.0`, auto-bootstrapped with a `SystemAPIUsers` RSA keypair `kubernetes.io/tls` Secret), and embedded rootless **PostgreSQL** (`oci://ghcr.io/joeckr/charts` `postgres` `0.4.0` / `ghcr.io/joeckr/postgres`, or external PostgreSQL via `externalPostgres.*`).
  - **Traefik Kubernetes Gateway API (`HTTPRoute` + `h2c`)**: Configures `appProtocol: kubernetes.io/h2c` on the ZITADEL Service so Traefik speaks cleartext HTTP/2 / gRPC behind Cloudflare Edge TLS, and routes `/ui/v2/login` automatically to Login V2.
  - **OpenTofu — Proxmox LXC (`deploy/tofu/proxmox-lxc/`)**: Self-contained, OCI-publishable module provisioning an unprivileged Proxmox VE LXC (`2 vCPU / 2048 MiB RAM / 16 GiB disk`) via `bpg/proxmox` with bundled Ansible (`deploy/tofu/proxmox-lxc/ansible/`) rendering `helm_chart_ref` into a Podman Quadlet `.kube` unit exposing `:8080` (Core) and `:3000` (Login V2).
- **Hardened for Talos Linux & PSS `restricted`**:
  - `runAsNonRoot: true`, `readOnlyRootFilesystem: true` (Core), `allowPrivilegeEscalation: false`, `capabilities.drop: ["ALL"]`, `seccompProfile.type: RuntimeDefault`, `automountServiceAccountToken: false`, and control-plane/master tolerations.
  - Supports pre-created Kubernetes Secrets (`zitadel.existingSecret`) and External Secrets Operator (ESO) to keep the 32-character masterkey, session cookie secret, and PostgreSQL credentials out of Git.
- **Local Preview (`compose.yml`)**:
  - Spin up ZITADEL Core + rootless PostgreSQL locally on `http://localhost:8080/ui/console` in seconds without requiring a cluster or hypervisor.
- **Environment, Tooling & CI (`mise`, `hk`, `.github/workflows/`)**:
  - Managed via `mise.toml` and `hk.pkl` with [`joeckr/ci-templates`](https://github.com/joeckr/ci-templates) (`v1.25.0`) workflows for linting (`actionlint`, `ansible-lint`, `commitlint`, `opentofu-docs`, `opentofu-lint`, `shellcheck`), security (`betterleaks`, `trivy-config`, `zizmor`), and automated semantic releases publishing both the Helm chart and OpenTofu Proxmox LXC module to GHCR.

---

## Documentation

Extended guides live under [`docs/`](docs/README.md):

- [Deployment Methods](docs/deployment.md) — Local Compose, Helm on Talos Kubernetes (with Cloudflare Tunnel, Traefik Gateway API `h2c`, OIDC, and Login V2 setup), OpenTofu + Ansible (Helm → Quadlet `.kube`) on Proxmox LXC, and full values reference.
- [GitOps (Flux CD & External Secrets)](docs/gitops.md) — Reconciling ZITADEL Helm and Proxmox LXC (`tofu-controller` + Ansible runner) with Flux CD and ESO secret injection.
- [Security & Hardened Architecture](docs/security.md) — Kubernetes PSS `restricted` compliance matrix, Trivy config policy notes, Proxmox LXC defaults, and hardened Podman setup.
- [Testing & Validation](docs/testing.md) — 3-tier container/Kubernetes validation workflow plus OpenTofu and Ansible checks.

---

## Directory Structure

```text
.
├── .github/
│   ├── dependabot.yml
│   └── workflows/
│       ├── dependabot-auto-merge.yml
│       ├── lint.yml                 # Lints workflows, Ansible, commits, OpenTofu, and shell scripts
│       ├── security.yml             # Scans for secrets, IaC misconfigs (Trivy), and workflow security
│       ├── release.yml              # Semantic release + Helm chart & OpenTofu OCI publishing to GHCR
│       └── test_release.yml         # PR dry-run test for releases, Helm, and OpenTofu packaging
├── deploy/
│   ├── helm/
│   │   ├── Chart.yaml               # Helm chart metadata + oci-postgres dependency
│   │   ├── Chart.lock               # Locked OCI subchart dependencies
│   │   ├── values.yaml              # Default configuration values (update domain/secrets)
│   │   ├── .helmignore              # Ignore rules for chart packaging
│   │   └── templates/               # Core, Login V2 (SystemAPIUsers RSA keypair), Secret, HTTPRoute
│   └── tofu/
│       └── proxmox-lxc/             # Self-contained OCI-publishable OpenTofu module + bundled Ansible
│           └── ansible/             # Renders Helm chart to a Podman Quadlet .kube unit
├── docs/
│   ├── README.md                    # Documentation index
│   ├── deployment.md                # Multi-target deployment & post-install guides
│   ├── gitops.md                    # Flux CD, tofu-controller, and External Secrets guide
│   ├── security.md                  # Hardened PSS restricted, Podman, and LXC security
│   └── testing.md                   # Validation and testing tiers
├── scripts/
│   └── template.sh                  # Helper script placeholder
├── .trivyignore.yaml                # Scoped Trivy config exceptions (KSV-0109, KSV-0014)
├── trivy.yaml                       # Trivy configuration referencing .trivyignore.yaml
├── compose.yml                      # Local ZITADEL + PostgreSQL Podman Compose preview stack
├── hk.pkl                           # hk git hooks and checks configuration
├── mise.toml                        # Mise tools and tasks
└── README.md
```

---

## Quick Start & Tasks

### Setup

```sh
# Install tools and git hooks
mise run install
```

### Available Tasks

Run tasks with `mise run <task>`:

| Task | Description | Command |
|---|---|---|
| `install` | Install tools, set up git hooks, and apply GitHub repo settings | `hk install --mise` (depends on `repo-settings`) |
| `repo-settings` | Enable delete-branch-on-merge, security alerts, and branch ruleset via `gh` | `gh repo edit ...` |
| `hk` (or `check`) | Run all linters and hook checks | `hk check --all` |
| `compose` | Start local ZITADEL + PostgreSQL preview stack | `podman compose up -d` |
| `down` | Stop local Podman Compose stack | `podman compose down` |
| `logs` | View Podman Compose logs | `podman compose logs -f` |
| `play` | Test Helm chart manifests locally with Podman Play Kube | `podman play kube rendered.yaml --publish-all` |
| `play-d` | Stop and remove Podman Play Kube pods | `podman play kube rendered.yaml --down` |
| `helm-d` | Build Helm chart dependencies | `helm dependency build deploy/helm/` |
| `helm-l` | Lint Helm chart | `helm lint deploy/helm/` |
| `helm-t` | Render Helm chart templates to `rendered.yaml` | `helm template test deploy/helm/ > rendered.yaml` |
| `helm-i` | Install Helm chart to current Kubernetes cluster | `helm install test deploy/helm/` |
| `helm-u` | Uninstall Helm chart release from cluster | `helm uninstall test` |
| `tofu-init` | Initialize OpenTofu for Proxmox LXC | `tofu -chdir=deploy/tofu/proxmox-lxc init` |
| `tofu-fmt` | Format OpenTofu files | `tofu -chdir=deploy/tofu/proxmox-lxc fmt -recursive` |
| `tofu-validate` | Validate OpenTofu configuration for Proxmox LXC | `tofu -chdir=deploy/tofu/proxmox-lxc validate` |
| `tofu-plan` | Plan OpenTofu changes for Proxmox LXC | `tofu -chdir=deploy/tofu/proxmox-lxc plan` |
| `tofu-apply` | Apply OpenTofu configuration for Proxmox LXC | `tofu -chdir=deploy/tofu/proxmox-lxc apply` |
| `tofu-destroy` | Destroy OpenTofu resources for Proxmox LXC | `tofu -chdir=deploy/tofu/proxmox-lxc destroy` |
| `tofu-test` | One-command Proxmox LXC test deploy using `terraform.tfvars` and `~/.proxmox/.env`, `~/.ssh/proxmox_lab` | `tofu init && tofu apply` |
| `tofu-test-d` | Destroy the Proxmox LXC created by `tofu-test` | `tofu destroy` |
| `tofu-docs` | Regenerate OpenTofu module README with `terraform-docs` | `terraform-docs markdown table ... deploy/tofu/proxmox-lxc` |
| `ansible-check` | Dry-run bundled Ansible playbook for Quadlet deployment | `ansible-playbook --check --diff -i deploy/tofu/proxmox-lxc/ansible/inventory.yml ...` |
| `ansible-deploy` | Deploy Quadlet units to target hosts with bundled Ansible | `ansible-playbook -i deploy/tofu/proxmox-lxc/ansible/inventory.yml ...` |
| `trivy-config` | Scan `deploy/` for IaC misconfigurations | `trivy config --severity CRITICAL,HIGH --exit-code 1 --skip-dirs deploy/helm/charts deploy` |
| `trivy-fs` | Scan repository filesystem for security vulnerabilities | `trivy fs .` |

---

## Conventional Commits & Releases

Commits must follow the [Conventional Commits](https://www.conventionalcommits.org/) specification:
- `feat: add new feature` -> Triggers a **minor** release (e.g., `v0.2.3` -> `v0.3.0`).
- `fix: resolve issue` -> Triggers a **patch** release (e.g., `v0.2.3` -> `v0.2.4`).
- `feat!: breaking change` -> Triggers a **major** release.
- `chore:`, `docs:`, `ci:`, `test:`, `refactor:` -> Maintenance changes (no release bump).

Upon merging to `main`, the `release.yml` workflow automatically computes the next version, updates `version` and `appVersion` in `deploy/helm/Chart.yaml`, creates a Git tag, publishes a GitHub Release, and packages and pushes both the Helm chart and the OpenTofu Proxmox LXC module to GHCR.

## Support

If you find this project useful, consider supporting my work on [Ko-fi](https://ko-fi.com/joeckr):

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/joeckr)

## License

Please refer to the `LICENSE` file for details.
