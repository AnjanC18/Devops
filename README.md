# Ansible-Driven GitOps Deployment

Automated Kubernetes cluster bootstrapping and **ArgoCD** deployment using **Ansible** and **Helm**, followed by continuous **GitOps** reconciliation via **ArgoCD (App-of-Apps)**, **Kustomize**, and **GitHub Actions**.

## Architecture

```mermaid
flowchart LR
    GitHub["GitHub (AnjanC18/Devops)<br/>Source of Truth"] -->|"CI: yamllint, ansible-lint,<br/>syntax-check, kustomize"| GHA["GitHub Actions"]
    subgraph Day0["Day-0 / Day-1: Ansible Control Plane"]
        PF["preflight"] --> K3S["k3s_cluster<br/>(skipped on Minikube)"] --> ARGO["argocd<br/>(Helm v4 / chart 7.7.10)"] --> BOOT["gitops_bootstrap<br/>(AppProject + root-<env>)"]
    end
    subgraph Day2["Day-2: Kubernetes (Minikube / K3s)"]
        ROOT["ArgoCD root-<env>"] --> NS["platform-namespaces-<env><br/>(Sync Wave 0)"]
        ROOT --> APP["sample-web-<env><br/>(Sync Wave 1 / Kustomize)"]
    end
    BOOT --> ROOT
    GitHub <-->|"Auto-sync / Prune / Self-heal"| ROOT
```

### Deployment Flow

```mermaid
flowchart TD
    A["1. Local Validation<br/>make validate"] --> B{"Target Platform?"}
    B -->|"Local Minikube"| C["make deploy-minikube<br/>(runs site.yml --skip-tags k3s)"]
    B -->|"Remote K3s VMs"| D["make bootstrap ENV=staging|prod<br/>(runs full site.yml + k3s_cluster)"]
    C --> E["ArgoCD Helm Install (non-HA)<br/>+ AppProject + root-dev"]
    D --> F["K3s Cluster + ArgoCD Helm Install<br/>+ AppProject + root-staging|prod"]
    E --> G["ArgoCD Syncs Wave 0 Namespaces<br/>& Wave 1 sample-web-dev"]
    F --> H["ArgoCD Syncs Env Overlays<br/>(auto in staging, manual gate in prod)"]
```

### Separation of Concerns
1. **Ansible (Day-0 / Day-1 Automation):**
   - `preflight`: Verifies required binaries (`kubectl`, `helm`) and Python `kubernetes` / `PyYAML` dependencies.
   - `k3s_cluster`: Optionally installs and joins `k3s` control-plane and worker nodes (`k3s_cluster_bootstrap: true` in `staging`/`prod`), or connects to an existing cluster (`dev` / Minikube via `--skip-tags k3s` or `KUBECONFIG`).
   - `argocd`: Installs ArgoCD via Helm (`kubernetes.core.helm`), configures RBAC and HA replicas per environment (non-HA in `dev`/`staging`, HA in `prod`), and registers private Git repo SSH credentials if provided.
   - `gitops_bootstrap`: Applies the environment `AppProject` and `root-<env>` ArgoCD `Application` pointing at `gitops/bootstrap/root-app-<env>.yaml`.
2. **ArgoCD + Kustomize (Day-2 GitOps):**
   - Watches `gitops/` and reconciles `namespaces` (sync-wave `0`) followed by `sample-web` (sync-wave `1`).
   - `dev` & `staging` enable automated sync, pruning, and self-heal; `prod` intentionally disables auto-sync for controlled promotion.

## Repository Layout

- `ansible/ansible.cfg` — Default inventory, roles path, and SSH pipelining settings.
- `ansible/collections/requirements.yml` — Required Galaxy collections (`kubernetes.core >=6.5.0,<7.0.0` for Helm 4, `community.general`, `ansible.posix`).
- `ansible/inventories/{dev,staging,prod}/` — Environment inventories and `group_vars/all.yml`.
- `ansible/playbooks/` — `site.yml` master playbook plus modular `bootstrap_cluster.yml`, `deploy_argocd.yml`, and `reconcile_gitops.yml`.
- `ansible/roles/` — `preflight`, `k3s_cluster`, `argocd`, `gitops_bootstrap`.
- `gitops/` — ArgoCD App-of-Apps manifests (`bootstrap/`), per-env namespaces (`infrastructure/namespaces/{dev,staging,prod}/`), `sample-web` base/overlays, and disposable `apps/gitops-smoke-test/`.
- `scripts/validate.sh` — Validation runner for Kustomize, `yamllint`, Ansible syntax checks, and `ansible-lint`.
- `docs/` — Detailed documentation for architecture, deployment, testing/demo, and troubleshooting.
- `.github/workflows/` — CI validation and CD bootstrap pipelines.

## Documentation

- [Architecture Overview & Diagrams](docs/architecture.md)
- [Deployment & Configuration Guide](docs/deployment-guide.md)
- [**Demo Runbook (start here for the presentation)**](docs/demo-runbook.md)
- [Testing & Faculty Demonstration Guide](docs/testing-and-demo.md)
- [Troubleshooting Guide](docs/troubleshooting.md)

## Quick Start

### 1. Install Prerequisites & Ansible Collections
```bash
python3 -m venv .venv
source .venv/bin/activate
pip install ansible-core ansible-lint yamllint kubernetes PyYAML
make collections
```

Ensure `kubectl` and `helm` (`v4.x` supported with `kubernetes.core >= 6.5.0`) are installed on your `PATH`.

### 2. Local Validation
```bash
make validate
```

### 3. Deploy to Local Minikube (`dev` / `staging` / `prod`)
Ensure Minikube is running (`kubectl config current-context` is `minikube`):
```bash
# Deploy Dev (default)
make deploy-minikube

# Or deploy a specific environment / all environments (non-HA ArgoCD on Minikube)
make deploy-minikube ENV=staging
make deploy-minikube ENV=prod
make deploy-minikube-all
```
This runs `preflight`, skips `k3s_cluster` (`--skip-tags k3s`), deploys non-HA ArgoCD via Helm, and bootstraps `platform-<env>` and `root-<env>`.

Access the ArgoCD UI locally:
```bash
kubectl port-forward svc/argocd-server -n argocd 8080:80
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d && echo
```

### 3b. Verify and Promote with Ansible
```bash
make verify-minikube ENV=dev      # asserts root/namespaces/app Applications are Synced + Healthy
make promote-minikube ENV=prod    # Ansible triggers the manual ArgoCD sync gate for prod
```
(`make verify` / `make promote` do the same against `staging`/`prod` k3s inventories.)

> Ansible requires Linux/macOS (or WSL on Windows).

### 4. Bootstrap Staging or Production (`k3s` + ArgoCD)
Update node IPs in `ansible/inventories/staging/hosts.yml` (or `prod/hosts.yml`), then run:
```bash
make bootstrap ENV=staging
```

## Verification Status

- **Completed & Verified**:
  - `make validate` (`0` failures, `0` warnings) and Kubernetes server-side dry-runs across all overlays, namespaces, and ArgoCD `Application` manifests.
  - Minikube non-HA ArgoCD (`argo-cd-7.7.10` / `v2.13.2`) and independent `dev` (`1/1`, auto-sync), `staging` (`2/2`, auto-sync), and `prod` (`3/3`, manual sync gate) deployments — all serving `HTTP 200 OK`.
  - Live self-healing (`sample-web-dev` `1 -> 2 -> 1`), Git-driven automatic synchronization (`5249634`), and Git-driven pruning (`bb8ca85`) verified via ArgoCD.

## GitHub Actions Secrets (for `cd-bootstrap.yml`)
Configure these repository/environment secrets in GitHub:
- `KUBECONFIG_B64`: Base64-encoded kubeconfig (for clusters not bootstrapped via SSH/k3s).
- `ANSIBLE_SSH_PRIVATE_KEY`: SSH key for `staging`/`prod` nodes when `k3s_cluster_bootstrap: true`.
- `GITOPS_REPO_SSH_KEY`: Deploy key for private GitOps repositories (optional for public repos).
