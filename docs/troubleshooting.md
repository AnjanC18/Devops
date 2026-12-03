# Troubleshooting Guide

## 1. `kubernetes.core` fails with Helm v4 (`Helm version must be >=3.0.0,<4.0.0`)
- **Cause**: `kubernetes.core` `< 6.5.0` rejects Helm `4.x`.
- **Fix**: Ensure `ansible/collections/requirements.yml` specifies `kubernetes.core` `>=6.5.0,<7.0.0` and run `make collections` (installs `6.6.0`).

## 2. `Failed to import the required Python library (kubernetes)` on `localhost`
- **Cause**: `interpreter_python = auto_silent` in `ansible/ansible.cfg` may resolve to a system Python (e.g., `/usr/local/bin/python3.14`) instead of `.venv/bin/python3`.
- **Fix**: `ansible/inventories/dev/hosts.yml` sets `ansible_python_interpreter: "{{ ansible_playbook_python }}"` on `localhost`, and `Makefile` (`deploy-minikube`) prepends `.venv/bin` to `PATH`.

## 3. `make validate` skips `yamllint` / `ansible-lint` when `.venv` is not activated
- **Cause**: Validation tools live in `.venv/bin`.
- **Fix**: `scripts/validate.sh` now resolves `REPO_ROOT`, exports `ANSIBLE_CONFIG="${REPO_ROOT}/ansible/ansible.cfg"`, and automatically prepends `${REPO_ROOT}/.venv/bin` to `PATH` when present.

## 4. `ansible-lint` `var-naming[no-role-prefix]` errors
- **Cause**: Variables in role `defaults/main.yml` or `register:`/`set_fact:` lacked their `<role_name>_` prefix.
- **Fix**: All role variables use consistent prefixes (`preflight_*`, `k3s_cluster_*`, `gitops_bootstrap_*`) across roles, templates, and `inventories/*/group_vars/all.yml`.

## 5. `staging` Application failing with revision `staging` not found
- **Cause**: `origin` only had a `main` branch while `staging` previously targeted `staging`.
- **Fix**: Updated `ansible/inventories/staging/group_vars/all.yml` (`gitops_repo_revision: "main"`) and `gitops/bootstrap/root-app-staging.yaml` (`targetRevision: main`). *(Requires pushing these local changes to `origin/main` before ArgoCD reconciles `root-staging`.)*

## 6. Shared `platform-namespaces-*` ownership conflict on a single cluster
- **Cause**: Previously all three `platform-namespaces-<env>` Applications pointed to a single shared namespace bundle, causing ArgoCD `SharedResourceWarning` if deployed together on Minikube.
- **Fix**: Split namespaces into `gitops/infrastructure/namespaces/{dev,staging,prod}/` and updated `gitops/bootstrap/root-app-{dev,staging,prod}.yaml` so each environment owns only its own namespace (`sample-web-{dev,staging,prod}`). *(Requires pushing to `origin/main` before enabling `root-staging` / `root-prod` on the same Minikube cluster as `root-dev`.)*

## 7. `helm list -a` error in Helm v4
- **Cause**: Helm v4 removed the `-a` shorthand on `helm list`.
- **Fix**: Use `helm list -n argocd` (or `--all-namespaces`).

## 8. Known CI/CD workflow caveats (`cd-bootstrap.yml`)
- `.github/workflows/cd-bootstrap.yml` uses `KUBECONFIG: ${{ env.HOME }}/.kube/config` (where `env.HOME` is unset unless explicitly defined in `env:`) and triggers `staging` deploys on pushes to `main` against placeholder IPs in `ansible/inventories/staging/hosts.yml`.
- Standalone runs of `deploy_argocd.yml` or `reconcile_gitops.yml` for `staging`/`prod` fall back to `preflight_kubeconfig_path: "/etc/rancher/k3s/k3s.yaml"`, which only exists on the remote `k3s` control plane unless overridden with `KUBECONFIG`.

## 9. `root-prod` shows `OutOfSync` while child `prod` apps are `Synced / Healthy`
- **Cause**: `gitops/bootstrap/root-app-prod.yaml` declares `syncPolicy: {}` on `platform-namespaces-prod`, which the Kubernetes API server strips (`omitempty`) from the live `Application` resource, creating a benign field diff on `root-prod`.
- **Note**: Both child Applications (`platform-namespaces-prod` and `sample-web-prod`) reconcile to `Synced / Healthy` once manually synced. Omitting `syncPolicy: {}` in `root-app-prod.yaml` resolves the diff.
