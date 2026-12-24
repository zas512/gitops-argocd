#!/usr/bin/env bash
set -euo pipefail
[[ $# -eq 2 && "$1" =~ ^(dev|prod)$ && "$2" =~ ^[a-f0-9]{40}$ ]] || {
  echo "Usage: $0 dev|prod COMMIT_SHA" >&2
  exit 1
}
k() { kubectl --context kind-gitops-lab -n argocd "$@"; }
# Hard-refresh once so the lab need not wait for the normal repository cache TTL.
k annotate application "demo-$1" argocd.argoproj.io/refresh=hard --overwrite
k wait --for=jsonpath='{.status.sync.revision}'="$2" "application/demo-$1" --timeout=300s
k wait --for=jsonpath='{.status.sync.status}'=Synced "application/demo-$1" --timeout=300s
k wait --for=jsonpath='{.status.health.status}'=Healthy "application/demo-$1" --timeout=300s
