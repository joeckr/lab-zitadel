# Testing & Validation Process

`lab-zitadel` defines a 3-tier testing process for container and Kubernetes workloads, alongside validation tasks for OpenTofu and Ansible deployments.

```text
┌─────────────────────────┐     ┌─────────────────────────┐     ┌─────────────────────────┐
│ Tier 1: Local Container │ ──> │ Tier 2: Podman Play     │ ──> │ Tier 3: K8s Cluster     │
│ Fast local prototyping  │     │ Validate K8s manifests  │     │ Live Helm verification  │
│ (compose.yml)           │     │ (podman play kube)      │     │ (helm upgrade/install)  │
└─────────────────────────┘     └─────────────────────────┘     └─────────────────────────┘
```

---

## Tier 1: Local Container Validation (`compose.yml`)

The [`compose.yml`](../compose.yml) configuration runs ZITADEL Core (`ghcr.io/zitadel/zitadel:v4.21.0`) and rootless PostgreSQL (`ghcr.io/joeckr/postgres:0.4.0`) locally using Podman Compose:

```sh
# Start PostgreSQL and ZITADEL in detached mode
mise run compose

# View container logs
mise run logs

# Verify health endpoint
curl http://localhost:8080/debug/healthz

# Open ZITADEL Console at http://localhost:8080/ui/console
# Default credentials: zitadel-admin@zitadel.localhost / Password1!

# Stop and remove containers
mise run down
```

**What this verifies:**
- Rootless PostgreSQL initialization and `pg_isready` health checks.
- ZITADEL `start-from-init` bootstrap against PostgreSQL on unprivileged port `8080`.
- Initial admin login and API availability.

---

## Tier 2: Local Kubernetes Manifest Testing (`mise run play`)

Before deploying to a live cluster, lint and render the Helm chart manifests and test them locally with Podman's `play kube`:

```sh
# Build subchart dependencies and lint the Helm chart
mise run helm-l

# Render templates to rendered.yaml and play locally
mise run play

# Teardown the played pods and resources
mise run play-d
```

**How `mise run play` works:**
1. Triggers `mise run helm-t`, which executes:
   ```sh
   helm dependency build deploy/helm/
   helm template test deploy/helm/ > rendered.yaml
   ```
2. Executes `podman play kube rendered.yaml --publish-all`, applying the pod `securityContext` (`runAsNonRoot: true`, dropped capabilities, seccomp profile) locally.

---

## Tier 3: Cluster Deployment & Testing on Kubernetes (`deploy/helm/`)

Validate the chart on a live Talos Linux Kubernetes cluster enforcing the `restricted` Pod Security Standard.

### 1. Cluster Prerequisites & Namespace Check

Ensure your `kubectl` context points to your cluster and the `zitadel` namespace enforces `restricted` PSS:

```sh
kubectl config current-context
kubectl get ns zitadel --show-labels
# Should include:
# pod-security.kubernetes.io/enforce=restricted
# pod-security.kubernetes.io/enforce-version=latest
```

### 2. Deploy and Verify

```sh
mise run helm-d
helm upgrade --install zitadel deploy/helm/ \
  --namespace zitadel \
  --values my-values.yaml
```

Check pods, PVCs, and Gateway API `HTTPRoute`:

```sh
# Check pods, PVCs, and HTTPRoute
kubectl -n zitadel get pods,pvc,httproute

# Inspect pod events for any Pod Security Admission warnings
kubectl -n zitadel describe pods -l app.kubernetes.io/name=lab-zitadel

# Check ZITADEL Core logs
kubectl -n zitadel logs -l app.kubernetes.io/name=lab-zitadel,app.kubernetes.io/component=server -f

# Check Login V2 logs
kubectl -n zitadel logs -l app.kubernetes.io/name=lab-zitadel,app.kubernetes.io/component=login -f

# Check PostgreSQL logs
kubectl -n zitadel logs -l app=zitadel-pg -f
```

Verify local access via port-forwarding (or visit `https://<your-domain>/ui/console` via Cloudflare Tunnel -> Traefik Gateway):

```sh
kubectl -n zitadel port-forward svc/zitadel-lab-zitadel 8080:8080
curl http://localhost:8080/debug/ready
```

### 3. Teardown

```sh
helm uninstall zitadel --namespace zitadel
```

---

## OpenTofu, Ansible, and Security Validation (`deploy/tofu/proxmox/lxc/`, `deploy/tofu/proxmox/oci/`)

Before committing or applying infrastructure changes to Proxmox VE:

```sh
# OpenTofu formatting, initialization, validation, and plan
mise run tofu-fmt
mise run tofu-init
mise run tofu-validate
mise run tofu-plan

# Regenerate module README tables
mise run tofu-docs

# Dry-run Ansible Quadlet deployment
mise run ansible-check

# Scan deploy/ for IaC misconfigurations
mise run trivy-config

# Run all repository lint and hook checks
mise run check
```
