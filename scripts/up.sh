#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
for cmd in docker kind kubectl git python3; do
  command -v "$cmd" >/dev/null || { echo "Missing prerequisite: $cmd" >&2; exit 1; }
done
cluster=gitops-lab
context=kind-$cluster
container=gitops-lab-repo
argocd_version=v3.6.7

mkdir -p .lab
if kind get clusters | grep -qx "$cluster"; then
  [[ -f .lab/owns-cluster ]] || { echo "Cluster $cluster exists but was not created by this checkout." >&2; exit 1; }
else
  kind create cluster --name "$cluster" --wait 180s
  touch .lab/owns-cluster
fi

if [[ -n "${GIT_REPO_URL:-}" ]]; then
  repo_url="$GIT_REPO_URL"
else
  ./scripts/seed.sh
  docker build -t gitops-lab-repo:local repo-server
  if docker container inspect "$container" >/dev/null 2>&1; then
    [[ "$(docker inspect -f '{{index .Config.Labels "gitops.lab.root"}}' "$container")" == "$PWD" ]] ||
      { echo "Container $container belongs to a different checkout." >&2; exit 1; }
    docker rm -f "$container" >/dev/null
  fi
  docker run -d --name "$container" --network kind \
    --label "gitops.lab.root=$PWD" --read-only --tmpfs /tmp \
    --security-opt no-new-privileges --cap-drop ALL \
    -v "$PWD/.lab/repos:/repos:ro" gitops-lab-repo:local >/dev/null
  repo_ip="$(docker inspect -f '{{(index .NetworkSettings.Networks "kind").IPAddress}}' "$container")"
  [[ -n "$repo_ip" ]] || { echo "No repository IP on kind network." >&2; exit 1; }
  repo_url="http://$repo_ip:8080/demo.git"
fi

k() { kubectl --context "$context" "$@"; }
for ns in argocd demo-dev demo-prod; do
  k create namespace "$ns" --dry-run=client -o yaml | k apply -f -
done
k apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/$argocd_version/manifests/install.yaml"
k -n argocd patch configmap argocd-cm --type merge -p '{"data":{"timeout.reconciliation":"30s","timeout.reconciliation.jitter":"0s"}}'
k -n argocd rollout status deployment/argocd-server --timeout=300s
k -n argocd rollout status deployment/argocd-repo-server --timeout=300s
k -n argocd rollout status statefulset/argocd-application-controller --timeout=300s
python3 scripts/render.py --repo "$repo_url" --revision "${GIT_REVISION:-main}" | k apply -f -
for app in demo-dev demo-prod; do
  k -n argocd wait --for=jsonpath='{.status.sync.status}'=Synced "application/$app" --timeout=300s
  k -n argocd wait --for=jsonpath='{.status.health.status}'=Healthy "application/$app" --timeout=300s
done
k -n argocd get applications
printf '\nArgo CD: kubectl --context %s -n argocd port-forward svc/argocd-server 8081:443\n' "$context"
