#!/usr/bin/env bash
set -euo pipefail

echo "==> Validating Kustomize manifests..."
for dir in \
  gitops/infrastructure/namespaces \
  gitops/apps/sample-web/overlays/dev \
  gitops/apps/sample-web/overlays/staging \
  gitops/apps/sample-web/overlays/prod; do
  echo "  -> $dir"
  kubectl kustomize "$dir" > /dev/null
done

if command -v yamllint >/dev/null 2>&1; then
  echo "==> Running yamllint..."
  yamllint -c .yamllint.yml .
else
  echo "==> Skipping yamllint (not installed)"
fi

if command -v ansible-playbook >/dev/null 2>&1; then
  echo "==> Running Ansible syntax checks..."
  for env in dev staging prod; do
    ansible-playbook -i "ansible/inventories/${env}/hosts.yml" ansible/playbooks/site.yml --syntax-check
  done
else
  echo "==> Skipping ansible-playbook syntax-check (not installed)"
fi

if command -v ansible-lint >/dev/null 2>&1; then
  echo "==> Running ansible-lint..."
  (cd ansible && ansible-lint -c ../.ansible-lint playbooks/ roles/)
else
  echo "==> Skipping ansible-lint (not installed)"
fi

echo "==> Validation complete."
