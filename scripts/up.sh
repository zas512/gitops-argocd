#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
for cmd in docker kind kubectl git python3 timeout; do
  command -v "$cmd" >/dev/null || { echo "Missing prerequisite: $cmd" >&2; exit 1; }
done
cluster=gitops-lab
context=kind-$cluster
argocd_version=v3.6.7

mkdir -p .lab/repos
if [[ -z "${GIT_REPO_URL:-}" ]]; then
  ./scripts/seed.sh
fi
if kind get clusters | grep -qx "$cluster"; then
  [[ -f .lab/owns-cluster ]] || { echo "Cluster $cluster exists but was not created by this checkout." >&2; exit 1; }
  docker exec "$cluster-control-plane" test -d /gitops-lab-repos ||
    { echo "This cluster predates the mounted repo service. Run ./scripts/down.sh and retry." >&2; exit 1; }
else
  python3 scripts/kind-config.py .lab/repos > .lab/kind-config.json
  kind create cluster --name "$cluster" --config .lab/kind-config.json --wait 180s
  touch .lab/owns-cluster
fi

k() { kubectl --context "$context" "$@"; }
trap 'echo "GitOps bootstrap failed; collecting lab diagnostics." >&2; ./scripts/diagnose.sh' ERR

for ns in argocd demo-dev demo-prod; do
  k create namespace "$ns" --dry-run=client -o yaml | k apply -f -
done

if [[ -n "${GIT_REPO_URL:-}" ]]; then
  repo_url="$GIT_REPO_URL"
else
  docker build -t gitops-lab-repo:local repo-server
  kind load docker-image gitops-lab-repo:local --name "$cluster"
  k apply -f repo-server/kubernetes.yaml
  k -n argocd rollout status deployment/gitops-lab-repo --timeout=180s
  repo_url=http://gitops-lab-repo.argocd.svc.cluster.local:8080/demo.git
fi

k apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/$argocd_version/manifests/install.yaml"
k wait --for=condition=Established crd/applications.argoproj.io crd/appprojects.argoproj.io --timeout=60s
k -n argocd patch configmap argocd-cm --type merge -p '{"data":{"timeout.reconciliation":"30s","timeout.reconciliation.jitter":"0s"}}'
k -n argocd rollout status deployment/argocd-server --timeout=300s
k -n argocd rollout status deployment/argocd-repo-server --timeout=300s
k -n argocd rollout status statefulset/argocd-application-controller --timeout=300s

if [[ -z "${GIT_REPO_URL:-}" ]]; then
  # Confirm the actual Argo CD repo-server can fetch the branch over in-cluster
  # DNS and HTTP before submitting applications. Do not proceed on a dead source.
  expected="$(git --git-dir=.lab/repos/demo.git rev-parse refs/heads/main)"
  found=""
  for _ in $(seq 1 10); do
    if response="$(timeout 15s kubectl --context "$context" -n argocd exec deployment/argocd-repo-server -- \
      git ls-remote "$repo_url" refs/heads/main)"; then
      found="$(awk '$2=="refs/heads/main" { print $1 }' <<< "$response")"
      [[ "$found" == "$expected" ]] && break
    fi
    sleep 2
  done
  if [[ "$found" != "$expected" ]]; then
    echo "Argo CD repo-server did not resolve the seeded branch." >&2
    ./scripts/diagnose.sh
    exit 1
  fi
  echo "Argo CD repo-server can read local Git commit $found"
  k -n argocd create secret generic gitops-lab-repository \
    --from-literal=type=git --from-literal=url="$repo_url" --dry-run=client -o json |
    python3 -c 'import json,sys; obj=json.load(sys.stdin); obj["metadata"]["labels"]={"argocd.argoproj.io/secret-type":"repository"}; print(json.dumps(obj))' |
    k apply -f -
fi

python3 scripts/render.py --repo "$repo_url" --revision "${GIT_REVISION:-main}" | k apply -f -
for app in demo-dev demo-prod; do
  k -n argocd wait --for=jsonpath='{.status.sync.status}'=Synced "application/$app" --timeout=300s
  k -n argocd wait --for=jsonpath='{.status.health.status}'=Healthy "application/$app" --timeout=300s
done
k -n argocd get applications
printf '\nArgo CD: kubectl --context %s -n argocd port-forward svc/argocd-server 8081:443\n' "$context"
