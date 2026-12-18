# GitOps with Flux CD, `tofu-controller`, and External Secrets

`lab-zitadel` is designed so **Flux CD** acts as the single GitOps operator for both deployment targets:

- **Kubernetes (`deploy/helm/`)** — Reconciled via Flux `HelmRelease` pointing at `oci://ghcr.io/joeckr/charts/lab-zitadel`.
- **Proxmox VE LXC (`deploy/tofu/proxmox/quadlets/` with bundled `ansible/` rendering `helm_chart_ref` to a Quadlet `.kube` unit)** — Published as an OCI module artifact to GHCR (`oci://ghcr.io/joeckr/tofu/proxmox/quadlets/lab-zitadel`) and reconciled via Flux [`tofu-controller`](https://github.com/flux-iac/tofu-controller) using an Ansible + Helm `tf-runner` image. An experimental Proxmox VE 9.1+ native OCI target is also published from `deploy/tofu/proxmox/oci/` (`oci://ghcr.io/joeckr/tofu/proxmox/oci/lab-zitadel`).
- **Secrets (Both Targets)** — Synced from your secret store into Kubernetes `Secret` objects by **External Secrets Operator (ESO)** and injected into Helm and OpenTofu/Ansible without committing credentials to Git.

```text
Git Repo (main) — Single Source of Truth: deploy/helm/
  ├── deploy/helm/       ──> Flux HelmRelease ──> K8s Pods (Core + Login V2 + Postgres; ESO Secret via existingSecret)
  └── deploy/tofu/       ──> Flux tofu-controller (Ansible + Helm runner)
        ├── bpg/proxmox  ──> Provisions/updates Proxmox LXC (zitadel)
        └── ansible      ──> Renders deploy/helm/ (0600 YAML w/ secrets) + zitadel.kube Quadlet + restarts systemd
                               ▲
External Secret Store ──> ESO ─┴─> K8s Secrets (Proxmox token, SSH key, app_secrets)
```

---

## 1. Syncing Secrets with External Secrets Operator (ESO)

Create `ExternalSecret` resources in your Flux cluster repo to materialize Kubernetes `Secret` objects:

1. **Proxmox API token** (`proxmox-credentials`) — contains key `proxmox_api_token` (or `PROXMOX_VE_API_TOKEN`).
2. **SSH private key** (`zitadel-ssh-key`) — contains key `id_ed25519` (mounted as a file into the `tofu-controller` runner pod).
3. **ZITADEL secrets**:
   - **Kubernetes (`zitadel-secrets`)** — referenced directly via `secret.existingSecret: zitadel-secrets` (keys: `ZITADEL_MASTERKEY`, `ZITADEL_SESSION_COOKIE_SECRET`, `ZITADEL_DATABASE_POSTGRES_USER_PASSWORD`, `ZITADEL_DATABASE_POSTGRES_ADMIN_PASSWORD`) and `postgres.auth.existingSecret` (key: `POSTGRES_PASSWORD`).
   - **Proxmox LXC (`zitadel-tofu-secrets`)** — passed to OpenTofu as a JSON-encoded map in key `app_secrets` so Ansible maps `ZITADEL_MASTERKEY`, `ZITADEL_SESSION_COOKIE_SECRET`, `POSTGRES_PASSWORD`, and optional `ZITADEL_FIRSTINSTANCE_ORG_HUMAN_PASSWORD` into the Helm values rendered into `/etc/containers/systemd/zitadel.yaml` (`0600`, `no_log: true`).

Example `ExternalSecret` for `app_secrets` (JSON map for `tofu-controller` `varsFrom`):

```yaml
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: zitadel-tofu-secrets
  namespace: flux-system
spec:
  refreshInterval: 1h
  secretStoreRef:
    name: cluster-secret-store
    kind: ClusterSecretStore
  target:
    name: zitadel-tofu-secrets
    template:
      data:
        # Maps directly to OpenTofu `variable "app_secrets"` (map(string)) via varsFrom
        app_secrets: |
          {{ dict "ZITADEL_MASTERKEY" .masterkey "ZITADEL_SESSION_COOKIE_SECRET" .session_cookie_secret "POSTGRES_PASSWORD" .postgres_password | toJson }}
  data:
    - secretKey: masterkey
      remoteRef:
        key: zitadel/config
        property: masterkey
    - secretKey: session_cookie_secret
      remoteRef:
        key: zitadel/config
        property: session_cookie_secret
    - secretKey: postgres_password
      remoteRef:
        key: zitadel/config
        property: postgres_password
```

---

## 2. Reconciling Proxmox LXC + Quadlet via Flux `tofu-controller`

Point a Flux `Terraform` custom resource at `./deploy/tofu/proxmox/quadlets` using an Ansible-enabled `tf-runner` image:

```yaml
apiVersion: infra.contrib.fluxcd.io/v1alpha2
kind: Terraform
metadata:
  name: zitadel-quadlets
  namespace: flux-system
spec:
  interval: 15m
  approvePlan: auto
  path: ./deploy/tofu/proxmox/quadlets
  sourceRef:
    kind: GitRepository
    name: lab-zitadel
    namespace: flux-system

  # Use an Ansible-enabled tf-runner image and mount the ESO-managed SSH private key
  runnerPodTemplate:
    spec:
      image: ghcr.io/<your-org>/tf-runner-ansible:<tag>
      volumes:
        - name: ssh-key
          secret:
            secretName: zitadel-ssh-key
            defaultMode: 0400
      volumeMounts:
        - name: ssh-key
          mountPath: /etc/ssh-key
          readOnly: true

  # Non-sensitive configuration
  vars:
    - name: proxmox_endpoint
      value: "https://pve.example.com:8006/"
    - name: node_name
      value: "pve"
    - name: hostname
      value: "zitadel"
    - name: template_file_id
      value: "local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst"
    - name: ipv4_address
      value: "192.168.1.50/24"
    - name: ipv4_gateway
      value: "192.168.1.1"
    - name: ssh_public_keys
      value:
        - "ssh-ed25519 AAAA... flux-tofu-runner"
    - name: enable_ansible
      value: true
    - name: helm_chart_ref
      value: "oci://ghcr.io/joeckr/charts/lab-zitadel"
    - name: helm_chart_version
      value: "0.2.3"
    - name: publish_ports
      value:
        - "8080:8080"
        - "3000:3000"
    - name: ansible_ssh_private_key_file
      value: "/etc/ssh-key/id_ed25519"

  # Sensitive inputs injected from ESO-managed Kubernetes Secrets
  varsFrom:
    - kind: Secret
      name: proxmox-credentials   # supplies `proxmox_api_token`
    - kind: Secret
      name: zitadel-tofu-secrets  # supplies `app_secrets`
```

### How Updates Flow Automatically

1. **Chart version or bundled playbook change**:
   - `main.tf` computes `deploy_config_hash` over `ansible/playbook.yml`, `hostname`, `helm_chart_ref`, `helm_chart_version`, and `publish_ports` and passes it to `ansible_playbook`.
   - When you bump `helm_chart_version` (or update the bundled playbook), Flux `tofu-controller` detects the hash change, runs `ansible-playbook`, re-renders the Helm chart into `/etc/containers/systemd/zitadel.yaml`, updates `zitadel.kube`, and reloads/restarts `zitadel`.
2. **Secret rotation in ESO**:
   - ESO updates the Kubernetes `Secret` -> `varsFrom` passes the updated `app_secrets` map -> OpenTofu re-runs `ansible_playbook` -> Ansible re-renders `/etc/containers/systemd/zitadel.yaml` (`0600`, `no_log: true`) with the rotated ZITADEL & PostgreSQL secrets and restarts `zitadel`.
3. **Container image updates**:
   - Handled automatically on the LXC by `podman-auto-update.timer` (enabled by Ansible) with automatic rollback if health checks fail.

---

## 3. Reconciling Kubernetes via Flux `HelmRelease`

For Kubernetes clusters, point a Flux `HelmRelease` at the published OCI chart from GHCR (`oci://ghcr.io/joeckr/charts/lab-zitadel`) and reference ESO-managed Kubernetes Secrets:

```yaml
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: zitadel
  namespace: zitadel
spec:
  interval: 15m
  chartRef:
    kind: OCIRepository
    name: lab-zitadel
    namespace: flux-system
  values:
    zitadel:
      externalDomain: "zitadel.joeckr.dev"
    secret:
      create: false
      existingSecret: zitadel-secrets
    httpRoute:
      enabled: true
      hostnames:
        - "zitadel.joeckr.dev"
    postgres:
      enabled: true
      auth:
        existingSecret: zitadel-pg-secret
      secret:
        create: false
```
