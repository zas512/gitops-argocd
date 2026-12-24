#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
if docker container inspect gitops-lab-repo >/dev/null 2>&1; then
  [[ "$(docker inspect -f '{{index .Config.Labels "gitops.lab.root"}}' gitops-lab-repo)" == "$PWD" ]] ||
    { echo "Refusing to delete a repository container owned by another checkout." >&2; exit 1; }
  docker rm -f gitops-lab-repo
fi
if [[ -f .lab/owns-cluster ]]; then
  kind delete cluster --name gitops-lab
  rm .lab/owns-cluster
fi
echo "Lab stopped. Local Git history remains in .lab."
