# Deployment & Configuration Guide

## 1. Software Prerequisites

Install on the control node (workstation):

- **Python**: `3.12+` (with `venv`)
- **Python packages** (inside `.venv`): `ansible-core`, `ansible-lint`, `yamllint`, `kubernetes`, `PyYAML`
- **CLI tools**:
  - `kubectl` (tested with `v1.35.11`, built-in Kustomize `v5.7.1`)
  - `helm` (tested with `v4.3.2`)
  - `minikube` (for local Kubernetes development)
- **Ansible Galaxy Collections** (defined in `ansible/collections/requirements.yml`):
  - `kubernetes.core` (`>=6.5.0,<7.0.0` — required for Helm 4 support)
  - `community.general` (`>=8.0.0,<11.0.0`)
  - `ansible.posix` (`>=1.5.0,<3.0.0`)

## 2. Initial Workstation Setup

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install --upgrade pip
pip install ansible-core ansible-lint yamllint kubernetes PyYAML
make collections
```

Verify the installed `kubernetes.core` version is `>= 6.5.0`:

```bash
ansible-galaxy collection list kubernetes.core
```

## 3. Configuration Files

- **Dev / Minikube**:
  - [ansible/inventories/dev/hosts.yml](../ansible/inventories/dev/hosts.yml) sets `localhost` with `ansible_connection: local` and `ansible_python_interpreter: "{{ ansible_playbook_python }}"` so `.venv` Python libraries (`kubernetes`, `PyYAML`) are always used.
  - [ansible/inventories/dev/group_vars/all.yml](../ansible/inventories/dev/group_vars/all.yml) sets `k3s_cluster_bootstrap: false`, `preflight_kubeconfig_path` from `KUBECONFIG` (or `~/.kube/config`), non-HA ArgoCD, and `gitops_repo_url` (`https://github.com/AnjanC18/Devops.git` on `main`).
- **Staging & Production (K3s)**:
  - Update host IPs and `ansible_user` in `ansible/inventories/{staging,prod}/hosts.yml` before targeting remote VMs.
  - `staging` currently uses `gitops_repo_revision: "main"` in `ansible/inventories/staging/group_vars/all.yml` and `targetRevision: main` in `gitops/bootstrap/root-app-staging.yaml` because no `staging` branch exists on GitHub yet.
  - Optionally export `GITOPS_REPO_SSH_KEY` (only with an SSH `gitops_repo_url`) when using a private repository.

## 4. Validation Workflow

Run all offline checks before any deployment:

```bash
make validate
```

`make validate` runs `scripts/validate.sh`, which:
1. Resolves the repository root and automatically uses `.venv/bin` if present.
2. Sets `ANSIBLE_CONFIG` to `ansible/ansible.cfg`.
3. Renders all 8 Kustomize targets (`namespaces` root + `dev`/`staging`/`prod` namespace packages, `sample-web` `dev`/`staging`/`prod` overlays, and `gitops-smoke-test`).
4. Runs `yamllint -c .yamllint.yml .`.
5. Runs `ansible-playbook ... site.yml --syntax-check` across `dev`, `staging`, and `prod`.
6. Runs `ansible-lint -c ../.ansible-lint playbooks/ roles/` under the `production` profile.

## 5. Local Minikube Deployment (`make deploy-minikube`)

Ensure Minikube is running and active (`minikube status` / `kubectl config current-context` returns `minikube`):

```bash
# Deploy Dev (default)
make deploy-minikube

# Or target a specific environment on Minikube (uses non-HA ArgoCD + Minikube kubeconfig)
make deploy-minikube ENV=staging
make deploy-minikube ENV=prod

# Or bootstrap Dev, Staging, and Prod AppProjects + Root Applications sequentially
make deploy-minikube-all
```

What `make deploy-minikube` executes:
1. Verifies `kubectl config current-context` is `minikube`.
2. Loads `ansible/ansible.cfg` and `inventories/dev/hosts.yml` (`localhost`), plus `@inventories/$(ENV)/group_vars/all.yml` with Minikube-safe overrides (`k3s_cluster_bootstrap=false`, `argocd_ha_enabled=false`, `argocd_insecure=true`, and `preflight_kubeconfig_path` from `KUBECONFIG` / `~/.kube/config`).
3. Runs `playbooks/site.yml --skip-tags k3s`:
   - `preflight`: Checks `kubectl`, `helm`, Python `kubernetes`/`yaml`, and `gitops_repo_url`/`env_name`.
   - `k3s_cluster`: Skipped completely (`--skip-tags k3s`).
   - `argocd`: Installs/upgrades Helm chart `argo/argo-cd` (`7.7.10`) in non-HA mode in namespace `argocd` and waits for `argocd-server`.
   - `gitops_bootstrap`: Applies `AppProject` `platform-<env>` and `Application` `root-<env>`, which reconciles `platform-namespaces-<env>` (Wave `0`, `gitops/infrastructure/namespaces/<env>`) and `sample-web-<env>` (Wave `1`, `gitops/apps/sample-web/overlays/<env>`).

## 6. Accessing the ArgoCD UI

Because `argocd-server` uses `ClusterIP` with `server.insecure: true` in `dev`:

```bash
# Port-forward ArgoCD UI to localhost:8080
kubectl port-forward svc/argocd-server -n argocd 8080:80

# Retrieve initial admin password (username: admin)
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d && echo
```

## 7. Multi-Node K3s Deployment (Staging / Prod)

The original K3s workflow remains unchanged via `make bootstrap`:

```bash
make bootstrap ENV=staging
# or
make bootstrap ENV=prod
```

This runs `preflight` -> `k3s_cluster` (installs `k3s` server & worker agents, fetches kubeconfig to `ansible/.kube/<env>-kubeconfig.yaml`) -> `argocd` -> `gitops_bootstrap`.

## 8. CI/CD Workflows

- **CI** (`.github/workflows/ci-validate.yml`): Runs `yamllint`, Ansible syntax checks, `ansible-lint`, and `kubectl kustomize` on PRs and pushes to `main` and `staging`.
- **CD** (`.github/workflows/cd-bootstrap.yml`): Manual `workflow_dispatch` (or push to `main` modifying `ansible/**`) executing a chosen playbook and inventory using `KUBECONFIG_B64`, `ANSIBLE_SSH_PRIVATE_KEY`, and `GITOPS_REPO_SSH_KEY` secrets.
