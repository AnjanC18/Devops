ENV ?= dev
PLAYBOOK ?= site.yml

.PHONY: collections lint validate bootstrap deploy-argocd reconcile kustomize-diff deploy-minikube deploy-minikube-all

collections:
	ansible-galaxy collection install -r ansible/collections/requirements.yml

lint:
	yamllint -c .yamllint.yml .
	cd ansible && ansible-lint -c ../.ansible-lint playbooks/ roles/

validate:
	bash scripts/validate.sh

bootstrap:
	cd ansible && ansible-playbook -i inventories/$(ENV)/hosts.yml playbooks/$(PLAYBOOK)

deploy-minikube:
	@test "$$(kubectl config current-context)" = "minikube" || { echo "Error: current kubectl context must be 'minikube'" >&2; exit 1; }
	cd ansible && PATH="$(CURDIR)/.venv/bin:$$PATH" ANSIBLE_CONFIG="$(CURDIR)/ansible/ansible.cfg" ansible-playbook -i inventories/dev/hosts.yml playbooks/site.yml --skip-tags k3s -e "@inventories/$(ENV)/group_vars/all.yml" -e "k3s_cluster_bootstrap=false" -e "argocd_ha_enabled=false" -e "argocd_insecure=true" -e "preflight_kubeconfig_path={{ lookup('env', 'KUBECONFIG') | default('~/.kube/config', true) }}"

deploy-minikube-all:
	$(MAKE) deploy-minikube ENV=dev
	$(MAKE) deploy-minikube ENV=staging
	$(MAKE) deploy-minikube ENV=prod

deploy-argocd:
	cd ansible && ansible-playbook -i inventories/$(ENV)/hosts.yml playbooks/deploy_argocd.yml

reconcile:
	cd ansible && ansible-playbook -i inventories/$(ENV)/hosts.yml playbooks/reconcile_gitops.yml

kustomize-diff:
	kubectl kustomize gitops/apps/sample-web/overlays/$(ENV)
