# Deployment Methods

`lab-zitadel` keeps [`deploy/helm/`](../deploy/helm/) as the **single source of truth** for the ZITADEL workload (ZITADEL Core + Login V2 UI + embedded `postgres` subchart), while organizing target-specific tooling under [`deploy/`](../deploy/) alongside a root [`compose.yml`](../compose.yml) for fast local iteration.

> [!IMPORTANT]
> **Update the Hostname & Domain for Your Environment**
> The default configuration in [`deploy/helm/values.yaml`](../deploy/helm/values.yaml) uses **`zitadel.joeckr.dev`**. Override `zitadel.externalDomain` and `httpRoute.hostnames` (plus `httpRoute.parentRefs` if your Traefik Gateway uses a different name or namespace) before deploying.

## Overview

| Method | Path | Target Environment |
|---|---|---|
| **Podman / Docker Compose** | [`compose.yml`](../compose.yml) | Local workstation / container runtime (ZITADEL Core + PostgreSQL) |
| **Helm Chart** | [`deploy/helm/`](../deploy/helm/) | Kubernetes clusters (Talos Linux + Traefik Gateway API `h2c` + Longhorn) and OCI chart source for Quadlet `.kube` |
| **OpenTofu + Ansible (Proxmox LXC)** | [`deploy/tofu/proxmox/quadlets/`](../deploy/tofu/proxmox/quadlets/) | Self-contained, OCI-publishable Proxmox LXC module with bundled Ansible (`ansible/`) |
| **OpenTofu (Proxmox Native OCI)** | [`deploy/tofu/proxmox/oci/`](../deploy/tofu/proxmox/oci/) | Experimental Proxmox VE 9.1+ native OCI-to-LXC (no Ansible/Podman; single ZITADEL container image) |

---

## 1. Local Preview (`compose.yml`)

Use [`compose.yml`](../compose.yml) to preview ZITADEL Core + PostgreSQL locally without a cluster or hypervisor:

```sh
# Start PostgreSQL and ZITADEL
mise run compose
# or: podman compose up -d

# Tail logs
mise run logs
# or: podman compose logs -f

# Stop and remove containers
mise run down
# or: podman compose down
```

- **ZITADEL Console**: [http://localhost:8080/ui/console](http://localhost:8080/ui/console)
- **Default Local Credentials**: `zitadel-admin@zitadel.localhost` / `Password1!`

---

## 2. Kubernetes via Helm (`deploy/helm/`)

### Prerequisites

1. **Talos Linux Kubernetes cluster** with `kubectl` and `helm` (`>= 3.14`) configured.
2. **Longhorn** installed with a `longhorn` `StorageClass` (or override `postgres.persistence.storageClass`).
3. **Traefik (v3+) with Kubernetes Gateway API** enabled and a `Gateway` resource created (defaults expect `name: traefik-gateway` in namespace `gateway`, listener `web`).
   - Ensure the `Gateway` listener allows routes from the namespace where you install this chart (e.g., `allowedRoutes.namespaces.from: All` or `Selector`).
   - Traefik v3+ reads `appProtocol: kubernetes.io/h2c` on the ZITADEL Service to forward HTTP/2 / gRPC traffic over cleartext when TLS is terminated externally.
4. **Cloudflare Tunnel (`cloudflared`)** configured to forward your ZITADEL hostname (`zitadel.joeckr.dev`) to your Traefik Kubernetes Gateway service:
   - In Cloudflare Zero Trust -> **Networks** -> **Tunnels** -> **Public Hostnames**:
     - **Subdomain / Domain**: `zitadel.joeckr.dev` (replace with your own domain)
     - **Service**: `http://gateway-traefik.gateway.svc.cluster.local:80` (adjust to match your Traefik service name and namespace)
     - **Additional application settings -> HTTP Settings**: enable **HTTP2 connection** (`http2Origin: true`) so gRPC streams pass cleanly through Cloudflare Tunnel to Traefik.
   - Ensure Cloudflare SSL/TLS encryption mode is set to **Full** or **Full (strict)**.

### Step 1: Create a Namespace

Label the namespace to enforce Kubernetes Pod Security Standards (`restricted`):

```sh
kubectl create namespace zitadel
kubectl label namespace zitadel \
  pod-security.kubernetes.io/enforce=restricted \
  pod-security.kubernetes.io/enforce-version=latest
```

### Step 2: Prepare Secrets (Recommended: Pre-Created Kubernetes Secret)

Using `secret.existingSecret` keeps sensitive values out of Helm values files and Git history. ZITADEL requires a **32-character** masterkey (`openssl rand -hex 16` produces exactly 32 hex characters):

```sh
# Generate random credentials
ZITADEL_MASTERKEY=$(openssl rand -hex 16)
ZITADEL_SESSION_COOKIE_SECRET=$(openssl rand -hex 24)
POSTGRES_PASSWORD=$(openssl rand -base64 24)

# Create ZITADEL Secret
kubectl -n zitadel create secret generic zitadel-secrets \
  --from-literal=ZITADEL_MASTERKEY="${ZITADEL_MASTERKEY}" \
  --from-literal=ZITADEL_SESSION_COOKIE_SECRET="${ZITADEL_SESSION_COOKIE_SECRET}" \
  --from-literal=ZITADEL_DATABASE_POSTGRES_USER_PASSWORD="${POSTGRES_PASSWORD}" \
  --from-literal=ZITADEL_DATABASE_POSTGRES_ADMIN_PASSWORD="${POSTGRES_PASSWORD}"
```

### Step 3: Create a Values Override File

Create a local `my-values.yaml` (do not commit secrets to Git). Update the domain, Gateway `parentRefs`, and PostgreSQL password to match your secret:

```yaml
zitadel:
  # Update this to your own domain!
  externalDomain: "zitadel.joeckr.dev"

secret:
  create: false
  existingSecret: "zitadel-secrets"

httpRoute:
  enabled: true
  parentRefs:
    - group: gateway.networking.k8s.io
      kind: Gateway
      name: traefik-gateway
      namespace: gateway
      sectionName: web
  hostnames:
    - "zitadel.joeckr.dev"

postgres:
  enabled: true
  persistence:
    storageClass: "longhorn"
    size: 5Gi
  auth:
    # Must match POSTGRES_PASSWORD in zitadel-secrets
    password: "<your-postgres-password>"
```

To use an external PostgreSQL database instead of the bundled `postgres` subchart, set `postgres.enabled: false` and configure `externalPostgres.*`.

### Step 4: Deploy with Helm

Build dependencies and install from the local repository:

```sh
mise run helm-d
helm upgrade --install zitadel deploy/helm/ \
  --namespace zitadel \
  --values my-values.yaml
```

Or install directly from the published OCI chart on GHCR:

```sh
helm upgrade --install zitadel oci://ghcr.io/joeckr/charts/lab-zitadel \
  --namespace zitadel \
  --values my-values.yaml
```

### Post-Install Setup

1. **Initial Console Login**:
   - Open `https://<your-domain>/ui/console` (or port-forward with `kubectl -n zitadel port-forward svc/zitadel-lab-zitadel 8080:8080`).
   - Sign in with the default admin user `zitadel-admin@zitadel.<your-domain>` and password `Password1!` (unless overridden via `zitadel.firstInstance.*`).
   - ZITADEL will immediately prompt you to change the initial admin password.
2. **Login V2 Authentication (SystemAPIUsers RSA Keypair)**:
   - Login V2 is enabled and auto-bootstrapped out of the box. Helm generates a persistent self-signed RSA keypair (`kubernetes.io/tls` Secret) on first install, mounts `tls.crt` into ZITADEL Core as a `SystemAPIUser` (`login-client`), and mounts `tls.key` into `zitadel-login` for Private Key JWT authentication.
   - To supply your own RSA keypair (e.g., via `cert-manager`), set `login.existingKeySecret` to the name of your `kubernetes.io/tls` Secret.
3. **OIDC & Reverse Proxy Integration**:
   - Configure OIDC applications directly in the ZITADEL Console under your project. Ensure redirect URIs match `https://<your-domain>` and that upstream proxies preserve `Host` and `X-Forwarded-Proto` headers over HTTP/2 (`h2c`).

### Key Configuration Values

| Parameter | Default | Description |
|---|---|---|
| `zitadel.image.repository` | `dhi.io/zitadel` | ZITADEL Core container image |
| `zitadel.image.tag` | `"v4.21.0"` | ZITADEL Core image tag |
| `zitadel.externalDomain` | `"zitadel.joeckr.dev"` | Public ZITADEL hostname (**update for your domain**) |
| `zitadel.externalPort` | `443` | Public external port |
| `zitadel.externalSecure` | `true` | Advertise HTTPS external URLs |
| `zitadel.tlsMode` | `"external"` | Internal TLS mode (`external` serves `h2c` for Traefik) |
| `secret.create` | `true` | Create a Kubernetes Secret from `secret.data` when `secret.existingSecret` is empty |
| `secret.existingSecret` | `""` | Pre-existing Kubernetes Secret name (skips creating Secret) |
| `secret.data.ZITADEL_MASTERKEY` | placeholder (32 chars) | 32-character encryption masterkey |
| `secret.data.ZITADEL_SESSION_COOKIE_SECRET` | placeholder (32 chars) | Login V2 session cookie signing secret (`>= 32` chars) |
| `zitadel.loginV2Required` | `true` | Enforce standalone Login V2 UI |
| `login.enabled` | `true` | Deploy `ghcr.io/zitadel/zitadel-login` Deployment & Service |
| `login.image.tag` | `"v4.21.0"` | ZITADEL Login V2 image tag |
| `login.basePath` | `"/ui/v2/login"` | Path prefix routed to the Login V2 container |
| `login.systemUserId` | `"login-client"` | Lowercase `SystemAPIUser` ID for Login V2 |
| `login.existingKeySecret` | `""` | Pre-existing `kubernetes.io/tls` RSA keypair Secret (auto-generated if empty) |
| `service.appProtocol` | `"kubernetes.io/h2c"` | Tells Traefik Gateway API to use HTTP/2 cleartext (`h2c`) |
| `httpRoute.enabled` | `true` | Create Gateway API `HTTPRoute` |
| `httpRoute.parentRefs` | `gateway/traefik-gateway` (`web`) | Target Traefik Kubernetes `Gateway` reference |
| `httpRoute.hostnames` | `["zitadel.joeckr.dev"]` | Hostnames matched by the `HTTPRoute` |
| `postgres.enabled` | `true` | Deploy embedded `oci://ghcr.io/joeckr/charts/postgres` subchart (`0.1.0`) |
| `postgres.workloadType` | `StatefulSet` | Workload controller for PostgreSQL (`StatefulSet` for K8s, `Deployment` for Quadlet) |
| `postgres.image.repository` / `tag` | `dhi.io/postgres:18.7-debian13` | DHI PostgreSQL image |
| `postgres.persistence.storageClass` | `"longhorn"` | StorageClass for PostgreSQL PVC |
| `postgres.persistence.size` | `5Gi` | Storage size for PostgreSQL PVC |

See [`deploy/helm/values.yaml`](../deploy/helm/values.yaml) for the complete list of configurable options.

---

## 3. Proxmox VE LXC via OpenTofu + Ansible + Quadlet `.kube`

> [!WARNING]
> **Proxmox LXC & OCI Deployments May Be Untested:**
> - **Proxmox LXC (`deploy/tofu/proxmox/quadlets/`)** renders `deploy/helm/` into a Podman Quadlet `.kube` unit inside an LXC. If changes are made to the Helm chart or if the chart is not designed specifically for Podman Quadlets, it may not work out of the box and may require some tweaking or corrections.
> - **Proxmox Native OCI (`deploy/tofu/proxmox/oci/`)** relies on native OCI-to-LXC support newly released in Proxmox VE 9.1+. It is experimental, may be untested, and is not guaranteed to work — it is included for experimentation.

Rather than maintaining a duplicate container definition, [`deploy/tofu/proxmox/quadlets/ansible/playbook.yml`](../deploy/tofu/proxmox/quadlets/ansible/playbook.yml) is bundled inside the OpenTofu module so the module can be published as a self-contained OCI artifact to GHCR (`oci://ghcr.io/joeckr/tofu/proxmox/quadlets/lab-zitadel`).

It renders `helm_chart_ref` (either `oci://ghcr.io/joeckr/charts/lab-zitadel` or `../../../helm` locally, automatically running `helm dependency build` for local paths) on the control node with `httpRoute.enabled=false`, maps `app_secrets` (`ZITADEL_MASTERKEY`, `ZITADEL_SESSION_COOKIE_SECRET`, `POSTGRES_PASSWORD`, and optional `ZITADEL_FIRSTINSTANCE_ORG_HUMAN_PASSWORD`) into Helm values, and deploys the rendered manifest as a native **Podman Quadlet `.kube` unit** (`/etc/containers/systemd/zitadel.kube` + `0600` `/etc/containers/systemd/zitadel.yaml`) publishing both ZITADEL Core (`8080:8080`) and Login V2 UI (`3000:3000`).

[`deploy/tofu/proxmox/quadlets/`](../deploy/tofu/proxmox/quadlets/) provisions the unprivileged Proxmox LXC (default: 2 vCPU, 2048 MiB RAM, 1024 MiB swap, 16 GiB disk) and invokes the Ansible playbook automatically via the `ansible/ansible` provider:

```sh
# 1. Copy example variables and customize
cp deploy/tofu/proxmox/quadlets/terraform.tfvars.example deploy/tofu/proxmox/quadlets/terraform.tfvars

# 2. Export Proxmox API credentials
export PROXMOX_VE_API_TOKEN="user@pam!token-id=token-secret"

# 3. Initialize, validate, plan, and apply (provisions LXC + runs Ansible)
mise run tofu-init
mise run tofu-validate
mise run tofu-plan
mise run tofu-apply

# 4. Tear down when done
mise run tofu-destroy
```

You can also run the bundled Ansible playbook standalone against any existing Linux host or LXC:

```sh
cp deploy/tofu/proxmox/quadlets/ansible/inventory.example.yml deploy/tofu/proxmox/quadlets/ansible/inventory.yml
mise run ansible-check
mise run ansible-deploy
```

An experimental native OCI-to-LXC target is also available at [`deploy/tofu/proxmox/oci/`](../deploy/tofu/proxmox/oci/) (published to `oci://ghcr.io/joeckr/tofu/proxmox/oci/lab-zitadel`) for running the single ZITADEL container image directly on Proxmox VE 9.1+ with an external PostgreSQL database (`mise run tofu-test proxmox/oci`).

See [`docs/gitops.md`](gitops.md) for running both Helm and OpenTofu/Ansible under Flux CD with External Secrets Operator.
