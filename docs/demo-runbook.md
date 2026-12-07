# Demo Runbook: Ansible-Driven GitOps

**One-line pitch:** Ansible *builds and drives* the platform (cluster, ArgoCD, bootstrap, verification, promotion).
Git is the *only* source of truth for what runs, and ArgoCD continuously reconciles the cluster to it.

| Layer | Tool | Responsibility |
| :--- | :--- | :--- |
| Provision / bootstrap | **Ansible** (`site.yml`) | preflight, k3s (optional), ArgoCD via Helm, AppProject + `root-<env>` |
| Desired state | **Git** (`gitops/`) | Kustomize base + per-env overlays, App-of-Apps |
| Reconciliation | **ArgoCD** | auto-sync, prune, self-heal (manual gate in prod) |
| Verify / promote | **Ansible** (`verify_gitops.yml`, `promote.yml`) | assert Synced/Healthy; trigger prod sync |
| CI/CD | **GitHub Actions** | lint + validate on PR; Ansible run via `cd-bootstrap.yml` |

> Ansible needs a Linux/macOS control node. On Windows run everything below inside **WSL (Ubuntu)** with
> Docker Desktop's WSL integration enabled, `minikube`, `kubectl`, `helm`, and the `.venv` from the README.

## Before class (5 min)
```bash
minikube start --cpus=2 --memory=4096
make validate
```

## Act 1 - Ansible bootstraps everything (Day-0/1)
```bash
make deploy-minikube ENV=dev          # preflight -> ArgoCD (Helm) -> AppProject -> root-dev
make verify-minikube ENV=dev          # Ansible waits until every Application is Synced/Healthy
kubectl get applications -n argocd
```
Say: *no `kubectl apply` of workloads happened. Ansible only planted one root Application pointing at Git.*

## Act 2 - Git drives the cluster
Edit `gitops/apps/sample-web/overlays/dev/kustomization.yaml` (change `APP_MESSAGE`), then:
```bash
git commit -am "demo: change message" && git push
kubectl get cm sample-web-config -n sample-web-dev -o jsonpath='{.data}'   # updates after ArgoCD sync
```

## Act 3 - Self-heal (drift is reverted)
```bash
kubectl scale deploy/sample-web -n sample-web-dev --replicas=3
kubectl get deploy sample-web -n sample-web-dev -w     # returns to Git's value
```

## Act 4 - Prune (delete in Git = delete in cluster)
Follow section 4 of [testing-and-demo.md](testing-and-demo.md) (`gitops-smoke-test`).

## Act 5 - Controlled promotion to prod (Ansible triggers the sync)
```bash
make deploy-minikube ENV=prod         # prod apps are created but NOT auto-synced (manual gate)
kubectl get applications -n argocd    # prod shows OutOfSync / Missing: intentional
make promote-minikube ENV=prod        # Ansible patches each Application's sync operation
make verify-minikube ENV=prod
```
Say: *dev/staging promote automatically; prod needs an explicit, auditable Ansible run.*

## Optional: ArgoCD UI
```bash
kubectl port-forward svc/argocd-server -n argocd 8080:80
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
```
Open http://localhost:8080 (user `admin`).

## Likely questions
- **Why Ansible if ArgoCD exists?** ArgoCD cannot install itself or the cluster; Ansible handles Day-0 and
  orchestration, ArgoCD handles Day-2 drift. Idempotent re-runs are safe.
- **What is App-of-Apps?** `root-<env>` points at `gitops/bootstrap/`, which defines child Applications (sync-wave 0 namespaces, wave 1 app).
- **Why no push to the cluster from CI?** Pull-based GitOps: the cluster pulls from Git, so no cluster credentials live in CI for Day-2.
