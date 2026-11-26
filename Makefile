ENV ?= dev
PLAYBOOK ?= site.yml

.PHONY: collections lint validate bootstrap deploy-argocd reconcile kustomize-diff

collections:
	ansible-galaxy collection install -r ansible/collections/requirements.yml

lint:
	yamllint -c .yamllint.yml .
	cd ansible && ansible-lint -c ../.ansible-lint playbooks/ roles/

validate:
	bash scripts/validate.sh

bootstrap:
	cd ansible && ansible-playbook -i inventories/$(ENV)/hosts.yml playbooks/$(PLAYBOOK)

deploy-argocd:
	cd ansible && ansible-playbook -i inventories/$(ENV)/hosts.yml playbooks/deploy_argocd.yml

reconcile:
	cd ansible && ansible-playbook -i inventories/$(ENV)/hosts.yml playbooks/reconcile_gitops.yml

kustomize-diff:
	kubectl kustomize gitops/apps/sample-web/overlays/$(ENV)
