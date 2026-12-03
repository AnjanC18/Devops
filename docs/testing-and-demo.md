# Testing & Faculty Demonstration Guide

This guide lists the verification checks and live demonstration steps for the deployed Minikube + ArgoCD GitOps stack.

## 1. End-to-End Health Verification

```bash
# 1. Offline validation (Kustomize, yamllint, Ansible syntax, ansible-lint)
make validate

# 2. Cluster & resource usage
kubectl get nodes -o wide
kubectl top nodes

# 3. ArgoCD release & pods (7 single-replica pods in non-HA mode)
helm list -n argocd
kubectl get pods,deploy,sts,svc -n argocd

# 4. ArgoCD AppProject & Applications
kubectl get appprojects.argoproj.io,applications.argoproj.io -n argocd -o wide

# 5. Deployed dev workload & namespaces
kubectl get ns sample-web-dev sample-web-staging sample-web-prod
kubectl get deploy,pods,svc,endpoints,cm -n sample-web-dev
kubectl get cm sample-web-config -n sample-web-dev -o jsonpath='{.data}' && echo
```

## 2. Service Availability Test (HTTP 200)

```bash
kubectl port-forward -n sample-web-dev svc/sample-web 18080:80 >/tmp/pf-sample-web.log 2>&1 &
PF_PID=$!
sleep 2
curl -sSfI http://127.0.0.1:18080/
kill "$PF_PID"
```

Expected: `HTTP/1.1 200 OK` from `nginx/1.27.5`.

## 3. Live Self-Healing Demonstration (`selfHeal: true`)

Demonstrates ArgoCD automatically reverting manual out-of-band cluster drift back to the Git-declared state (`replicas: 1`):

```bash
# 1. Confirm desired state is 1 replica
kubectl get deploy sample-web -n sample-web-dev

# 2. Introduce manual drift (scale to 2 replicas)
kubectl scale deployment/sample-web -n sample-web-dev --replicas=2
kubectl get deploy sample-web -n sample-web-dev

# 3. Watch ArgoCD revert replicas back to 1 automatically
kubectl wait --for=jsonpath='{.spec.replicas}'=1 deployment/sample-web -n sample-web-dev --timeout=90s
kubectl get deploy,pods -n sample-web-dev
kubectl get application sample-web-dev -n argocd
```

## 4. Automatic Synchronization & Pruning Demonstration (`gitops-smoke-test`)

A disposable, zero-pod test application is located at [gitops/apps/gitops-smoke-test/](../gitops/apps/gitops-smoke-test/kustomization.yaml) with an ArgoCD `Application` manifest at [argocd-app.yaml](../gitops/apps/gitops-smoke-test/argocd-app.yaml) (`automated: prune: true, selfHeal: true`).

### Step A — Initial Sync Verification
```bash
kubectl apply -f gitops/apps/gitops-smoke-test/argocd-app.yaml
kubectl get application gitops-smoke-test -n argocd
kubectl get cm -n gitops-smoke-test
```

### Step B — Auto-Sync Test (Git Change -> Cluster Update)
1. Add a harmless disposable ConfigMap manifest (e.g., `auto-sync-check.yaml` defining `smoke-test-autosync`) and list it under `resources:` in `gitops/apps/gitops-smoke-test/kustomization.yaml`.
2. Run `make validate`, commit, and push to `origin/main`.
3. Verify ArgoCD automatically syncs the new revision and creates the ConfigMap:
   ```bash
   kubectl get application gitops-smoke-test -n argocd -o wide
   kubectl get cm smoke-test-autosync -n gitops-smoke-test -o jsonpath='{.data}' && echo
   ```
   *(Verified on revision `5249634892ad139a14cf9588f22e0a6d09840059`: `gitops-smoke-test` reached `Synced`/`Healthy` and created `smoke-test-autosync`.)*

### Step C — Pruning Test (`prune: true`)
1. Remove the disposable ConfigMap manifest from `gitops/apps/gitops-smoke-test/kustomization.yaml` (and delete the file).
2. Run `make validate`, commit, and push to `origin/main`.
3. Verify ArgoCD automatically prunes the deleted ConfigMap from `gitops-smoke-test`:
   ```bash
   kubectl get cm -n gitops-smoke-test
   ```
   *(Verified on revision `bb8ca85ea6a1c8522024e40efad9ab75258dcc5a`: `gitops-smoke-test` reached `Synced`/`Healthy`, reporting `pruned` for the removed ConfigMaps while leaving `smoke-test-config` intact.)*

### Step D — Cleanup
```bash
kubectl delete -f gitops/apps/gitops-smoke-test/argocd-app.yaml
```

## 5. Multi-Environment Dry-Run Verification (Pre-Push)

Before pushing `root-app-{staging,prod}.yaml` and per-env namespaces to GitHub, validate manifests against the Minikube API server without mutating running workloads:

```bash
for d in \
  gitops/infrastructure/namespaces/dev \
  gitops/infrastructure/namespaces/staging \
  gitops/infrastructure/namespaces/prod \
  gitops/apps/sample-web/overlays/dev \
  gitops/apps/sample-web/overlays/staging \
  gitops/apps/sample-web/overlays/prod; do
  kubectl kustomize "$d" | kubectl apply --dry-run=server -f -
done

kubectl apply -f gitops/apps/gitops-smoke-test/namespace.yaml
kubectl kustomize gitops/apps/gitops-smoke-test | kubectl apply --dry-run=server -f -
kubectl delete -f gitops/apps/gitops-smoke-test/namespace.yaml

for f in gitops/bootstrap/root-app-*.yaml gitops/apps/gitops-smoke-test/argocd-app.yaml; do
  kubectl apply --dry-run=server -f "$f"
done
```

## 6. Verified Test Status

| Check / Test | Status | Verified Details |
| :--- | :--- | :--- |
| `make validate` (Kustomize, `yamllint`, Ansible syntax, `ansible-lint`) | **Passed** | `0` failures, `0` warnings (`production` profile) |
| Server-side dry-runs (namespaces, overlays, smoke-test, ArgoCD apps) | **Passed** | Verified against live Minikube API server |
| `make deploy-minikube ENV=dev` & `sample-web-dev` HTTP `200` | **Passed** | `1/1 Running`, `root-dev`, `platform-namespaces-dev`, `sample-web-dev` `Synced`/`Healthy` |
| `make deploy-minikube ENV=staging` & `sample-web-staging` HTTP `200` | **Passed** | `2/2 Running`, `root-staging`, `platform-namespaces-staging`, `sample-web-staging` `Synced`/`Healthy` |
| `make deploy-minikube ENV=prod` + manual sync & `sample-web-prod` HTTP `200` | **Passed** | `3/3 Running`, `platform-namespaces-prod` & `sample-web-prod` `Synced`/`Healthy` (`root-prod` `Healthy`, shows `OutOfSync` on empty `syncPolicy: {}` diff) |
| Live Self-Healing (`sample-web-dev` scale `1 -> 2 -> 1`) | **Passed** | Auto-reverted by ArgoCD in ~2s |
| Git-driven Auto-Sync (`gitops-smoke-test` rev `5249634`) | **Passed** | `smoke-test-autosync` ConfigMap auto-synced from GitHub commit |
| Git-driven Pruning (`gitops-smoke-test` rev `bb8ca85`) | **Passed** | `smoke-test-autosync` & `smoke-test-prunable` pruned upon removal from Git |
