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

A disposable, zero-pod test application is prepared at [gitops/apps/gitops-smoke-test/](../gitops/apps/gitops-smoke-test/kustomization.yaml) with an ArgoCD `Application` manifest at [argocd-app.yaml](../gitops/apps/gitops-smoke-test/argocd-app.yaml) (`automated: prune: true, selfHeal: true`).

> **Prerequisite**: Push the updated `gitops/` manifests (including `gitops/apps/gitops-smoke-test/`, per-env `gitops/infrastructure/namespaces/`, and `gitops/bootstrap/root-app-*.yaml`) to `origin/main` first so ArgoCD can fetch them from GitHub.

### Step A — Initial Sync Verification
```bash
kubectl apply -f gitops/apps/gitops-smoke-test/argocd-app.yaml
kubectl get application gitops-smoke-test -n argocd
kubectl get cm -n gitops-smoke-test
```
Expected: Both `smoke-test-config` and `smoke-test-prunable` appear in namespace `gitops-smoke-test`, and `gitops-smoke-test` shows `Synced` / `Healthy`.

### Step B — Auto-Sync Test (Git Change -> Cluster Update)
1. Update `REVISION_MARKER: "v2"` in `gitops/apps/gitops-smoke-test/configmap.yaml`.
2. Run `make validate`, commit, and push to `origin/main`.
3. Verify ArgoCD automatically syncs the updated ConfigMap:
   ```bash
   kubectl get cm smoke-test-config -n gitops-smoke-test -o jsonpath='{.data}' && echo
   ```

### Step C — Pruning Test (`prune: true`)
1. Remove `- disposable-prune-check.yaml` from `gitops/apps/gitops-smoke-test/kustomization.yaml`.
2. Run `make validate`, commit, and push to `origin/main`.
3. Verify ArgoCD automatically deletes `smoke-test-prunable` from `gitops-smoke-test`:
   ```bash
   kubectl get cm -n gitops-smoke-test
   ```
   Expected: `smoke-test-prunable` is pruned while `smoke-test-config` remains `Synced` / `Healthy`.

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

## 6. Verified vs. Pending Test Status

| Check / Test | Status | Notes |
| :--- | :--- | :--- |
| `make validate` (Kustomize, `yamllint`, Ansible syntax, `ansible-lint`) | **Passed** | `0` failures, `0` warnings (`production` profile) |
| Server-side dry-runs (namespaces, overlays, smoke-test, ArgoCD apps) | **Passed** | Verified against live Minikube API server |
| `make deploy-minikube ENV=dev` & `sample-web-dev` HTTP `200` | **Passed** | `root-dev`, `platform-namespaces-dev`, `sample-web-dev` `Synced`/`Healthy` |
| Live Self-Healing (`sample-web-dev` scale `1 -> 2 -> 1`) | **Passed** | Auto-reverted by ArgoCD in ~2s |
| `staging` & `prod` live ArgoCD deployment on Minikube | **Pending** | Blocked until updated local manifests are pushed to `origin/main` |
| Git-driven Auto-Sync & Pruning (`gitops-smoke-test`) | **Pending** | Blocked until pushed to `origin/main` and reconciled by ArgoCD |
