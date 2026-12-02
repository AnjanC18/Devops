# Architecture Overview

This project separates **Day-0 / Day-1 imperative cluster & control-plane bootstrapping (Ansible)** from **Day-2 declarative continuous reconciliation (ArgoCD + Kustomize)**, backed by **GitHub** and **GitHub Actions**.

## High-Level System Architecture

```mermaid
flowchart LR
    Dev["Contributor / CI"] -->|"git push / PR"| GH["GitHub Repo<br/>AnjanC18/Devops"]
    GH -->|"ci-validate.yml<br/>yamllint, ansible-lint,<br/>syntax-check, kustomize"| CI["GitHub Actions"]

    subgraph Control["Ansible Automation (Day-0 / Day-1)"]
        PF["preflight<br/>CLI & Python checks"]
        K3S["k3s_cluster<br/>Optional K3s install<br/>(skipped on Minikube)"]
        ARGO["argocd<br/>Helm chart 7.7.10<br/>(non-HA on dev/Minikube)"]
        BOOT["gitops_bootstrap<br/>AppProject + root-<env>"]
        PF --> K3S --> ARGO --> BOOT
    end

    subgraph Cluster["Kubernetes Cluster (Minikube / K3s)"]
        subgraph ArgoNS["Namespace: argocd"]
            CTRL["argocd-application-controller"]
            REPO["argocd-repo-server"]
            SRV["argocd-server (ClusterIP)"]
            ROOT["Application: root-dev"]
        end
        subgraph Apps["Workload Namespaces"]
            NSAPP["platform-namespaces-dev<br/>(Sync Wave 0)"]
            WEBAPP["sample-web-dev<br/>(Sync Wave 1)"]
            POD["Deployment: sample-web<br/>nginx-unprivileged:1.27-alpine"]
            SVC["Service: sample-web (ClusterIP :80)"]
            CM["ConfigMap: sample-web-config"]
        end
    end

    Dev -->|"make deploy-minikube<br/>or make bootstrap"| Control
    BOOT -->|"Creates CRs"| ROOT
    GH <-->|"Polls / Syncs gitops/"| REPO
    ROOT --> NSAPP
    ROOT --> WEBAPP
    WEBAPP --> POD
    WEBAPP --> SVC
    WEBAPP --> CM
```

## Deployment Flow (Minikube vs. K3s)

```mermaid
sequenceDiagram
    actor User as Contributor
    participant Make as Makefile
    participant Ans as Ansible (site.yml)
    participant K8s as Minikube / K3s API
    participant Helm as Helm v4 + kubernetes.core
    participant Argo as ArgoCD Controllers
    participant Git as GitHub (AnjanC18/Devops)

    User->>Make: make validate
    Make-->>User: Kustomize, yamllint, syntax-check, ansible-lint OK

    alt Local Minikube Workflow
        User->>Make: make deploy-minikube
        Make->>Ans: site.yml -i inventories/dev/hosts.yml --skip-tags k3s
        Ans->>Ans: preflight (kubectl, helm, kubernetes, PyYAML)
        Note over Ans: k3s_cluster skipped via --skip-tags k3s
    else Multi-node K3s Workflow
        User->>Make: make bootstrap ENV=staging|prod
        Ans->>K8s: k3s_cluster installs k3s server + agents, fetches kubeconfig
    end

    Ans->>Helm: Deploy argo/argo-cd v7.7.10 into namespace argocd
    Helm->>K8s: Install ArgoCD (non-HA in dev/staging, HA in prod)
    Ans->>K8s: Apply AppProject platform-<env> & Application root-<env>
    Argo->>Git: Fetch gitops/bootstrap/root-app-<env>.yaml
    Argo->>K8s: Sync Wave 0 -> platform-namespaces-<env>
    Argo->>K8s: Sync Wave 1 -> sample-web-<env> (Kustomize overlay)
```

## Repository Structure

- `ansible/ansible.cfg` — Default inventory (`inventories/dev/hosts.yml`), `roles_path = roles`, collections path, pipelining, and SSH settings.
- `ansible/collections/requirements.yml` — Galaxy dependencies: `kubernetes.core` (`>=6.5.0,<7.0.0` for Helm 4), `community.general`, and `ansible.posix`.
- `ansible/inventories/{dev,staging,prod}/` — Per-environment `hosts.yml` and `group_vars/all.yml`.
- `ansible/playbooks/` — `site.yml` master playbook importing `bootstrap_cluster.yml`, `deploy_argocd.yml`, and `reconcile_gitops.yml`.
- `ansible/roles/` — `preflight`, `k3s_cluster`, `argocd`, and `gitops_bootstrap`.
- `gitops/bootstrap/` — Root App-of-Apps manifests (`root-app-{dev,staging,prod}.yaml`).
- `gitops/infrastructure/namespaces/` — Per-environment Kustomize namespace packages (`dev/`, `staging/`, `prod/`) plus an aggregating root `kustomization.yaml`.
- `gitops/apps/sample-web/` — Base manifests (`Deployment`, `Service`, `ConfigMap`) and `dev`/`staging`/`prod` Kustomize overlays.
- `gitops/apps/gitops-smoke-test/` — Disposable ConfigMap-only Kustomize package and ArgoCD `Application` (`argocd-app.yaml`) for auto-sync and pruning tests.
- `scripts/validate.sh` — Unified offline validation runner invoked by `make validate`.
- `.github/workflows/` — `ci-validate.yml` (CI checks) and `cd-bootstrap.yml` (manual/push Ansible runner).

## Environment Matrix

| Setting | `dev` (Minikube) | `staging` (K3s / Minikube) | `prod` (K3s / Minikube) |
| :--- | :--- | :--- | :--- |
| `k3s_cluster_bootstrap` | `false` (`deploy-minikube`) | `true` (`false` in `deploy-minikube`) | `true` (`false` in `deploy-minikube`) |
| `gitops_repo_revision` | `main` | `main` (until `staging` branch exists) | `main` |
| `argocd_ha_enabled` | `false` (non-HA, 1 replica) | `false` (non-HA) | `true` on K3s (`false` in `deploy-minikube`) |
| `argocd_insecure` | `true` | `false` (`true` in `deploy-minikube`) | `false` (`true` in `deploy-minikube`) |
| `gitops_bootstrap_auto_sync` | `true` (prune + self-heal) | `true` (prune + self-heal) | `false` (manual sync gate) |
| Namespace Path | `gitops/infrastructure/namespaces/dev` | `gitops/infrastructure/namespaces/staging` | `gitops/infrastructure/namespaces/prod` |
| `sample-web` Replicas | `1` | `2` | `3` |
| `sample-web` Resources | `50m`/`64Mi` req, `200m`/`128Mi` lim | `50m`/`64Mi` req, `200m`/`128Mi` lim | `100m`/`128Mi` req, `500m`/`256Mi` lim |

## Resource Profile (Laptop / Minikube)

With `argocd_ha_enabled: false` and `dev` overlay (`replicas: 1`), the full ArgoCD control plane (7 single-replica pods) plus `sample-web-dev` (1 pod) alongside existing `minikube` system pods, `metrics-server`, and `kubernetes-dashboard` fits comfortably within ~1.3–1.5 GiB RAM on a 7+ GiB laptop (~18% memory utilization).
