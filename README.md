# Ansible-Driven GitOps Deployment

Production-ready scaffolding for bootstrapping Kubernetes clusters and **ArgoCD** with **Ansible**, then continuously reconciling infrastructure and application workloads via **GitOps** (App-of-Apps + Kustomize) and **GitHub Actions**.

## Architecture

```
GitHub Repo (Source of Truth)
 ├── ansible/                   <-- Control plane & cluster bootstrap (Day-0 / Day-1)
 │    ├── playbooks/site.yml    ──► preflight -> k3s_cluster -> argocd -> gitops_bootstrap
 │    └── inventories/{dev,staging,prod}
 ├── gitops/                    <-- Continuous reconciliation (Day-2 via ArgoCD)
 │    ├── bootstrap/            ──► Root App-of-Apps per environment
 │    ├── infrastructure/       ──► Cluster namespaces & platform add-ons
 │    └── apps/sample-web/      ──► Kustomize base + dev/staging/prod overlays
 └── .github/workflows/
      ├── ci-validate.yml       ──► yamllint, ansible-lint, syntax-check, kustomize build
      └── cd-bootstrap.yml      ──► Manual/push-triggered Ansible bootstrap & reconcile
```

### Separation of Concerns
1. **Ansible (Day-0 / Day-1 Automation):**
   - `preflight`: Verifies required binaries (`kubectl`, `helm`) and Python `kubernetes` / `PyYAML` dependencies.
   - `k3s_cluster`: Optionally installs and joins `k3s` control-plane and worker nodes (`bootstrap_k3s: true` in `staging`/`prod`), or connects to an existing cluster (`dev` via `KUBECONFIG`).
   - `argocd`: Installs ArgoCD via Helm (`kubernetes.core.helm`), configures RBAC and HA replicas per environment, and registers private Git repo SSH credentials if provided.
   - `gitops_bootstrap`: Applies the environment `AppProject` and `root-<env>` ArgoCD `Application` pointing at `gitops/bootstrap/root-app-<env>.yaml`.
2. **ArgoCD + Kustomize (Day-2 GitOps):**
   - Watches `gitops/` and reconciles `namespaces` (sync-wave `0`) followed by `sample-web` (sync-wave `1`).
   - `dev` & `staging` enable automated sync, pruning, and self-heal; `prod` intentionally disables auto-sync for controlled promotion.

## Repository Layout

- `ansible/ansible.cfg` — Default inventory, roles path, and SSH pipelining settings.
- `ansible/collections/requirements.yml` — Required Galaxy collections (`kubernetes.core`, `community.general`, `ansible.posix`).
- `ansible/inventories/{dev,staging,prod}/` — Environment inventories and `group_vars/all.yml`.
- `ansible/playbooks/` — `site.yml` master playbook plus modular `bootstrap_cluster.yml`, `deploy_argocd.yml`, and `reconcile_gitops.yml`.
- `ansible/roles/` — `preflight`, `k3s_cluster`, `argocd`, `gitops_bootstrap`.
- `gitops/` — ArgoCD App-of-Apps manifests and Kustomize base/overlays for `sample-web`.
- `.github/workflows/` — CI validation and CD bootstrap pipelines.

## Quick Start

### 1. Configure Repository URL
Update `gitops_repo_url` in:
- `ansible/inventories/{dev,staging,prod}/group_vars/all.yml`
- `gitops/bootstrap/root-app-{dev,staging,prod}.yaml`

### 2. Install Prerequisites & Ansible Collections
```bash
pip install ansible-core kubernetes PyYAML
make collections
```

### 3. Bootstrap Dev (Existing Local Cluster: kind / minikube / Docker Desktop)
```bash
export KUBECONFIG=~/.kube/config
make bootstrap ENV=dev
```

### 4. Bootstrap Staging or Production (`k3s` + ArgoCD)
Update node IPs in `ansible/inventories/staging/hosts.yml` (or `prod/hosts.yml`), then run:
```bash
make bootstrap ENV=staging
```

### 5. Local Validation
```bash
make validate
```

## GitHub Actions Secrets (for `cd-bootstrap.yml`)
Configure these repository/environment secrets in GitHub:
- `KUBECONFIG_B64`: Base64-encoded kubeconfig (for clusters not bootstrapped via SSH/k3s).
- `ANSIBLE_SSH_PRIVATE_KEY`: SSH key for `staging`/`prod` nodes when `bootstrap_k3s: true`.
- `GITOPS_REPO_SSH_KEY`: Deploy key for private GitOps repositories (optional for public repos).
