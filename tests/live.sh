#!/usr/bin/env bash
# Run against a freshly started local lab. Creates and reverts a local Git commit.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
[[ -f .lab/owns-cluster && -d .lab/working/.git ]] || {
  echo "Start a local (not remote-repository) lab with scripts/up.sh." >&2
  exit 1
}
working=.lab/working
page="$working/manifests/overlays/dev/index.html"
[[ -z "$(git -C "$working" status --porcelain)" ]] || {
  echo "The live test requires a clean lab working clone." >&2
  exit 1
}
grep -Fq 'dev release 1' "$page" || {
  echo "Run the live test against the original dev page." >&2
  exit 1
}

k() { kubectl --context kind-gitops-lab "$@"; }

check_page() (
  set -euo pipefail
  ns="$1"
  expected="$2"
  port="$3"
  log="$(mktemp)"
  k -n "$ns" rollout status deployment/web --timeout=180s
  k -n "$ns" port-forward --address=127.0.0.1 svc/web "$port:80" >"$log" 2>&1 &
  pid=$!
  trap 'kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; rm -f "$log"' EXIT
  for _ in $(seq 1 30); do
    if response="$(curl --fail --silent --max-time 2 "http://127.0.0.1:$port/")" &&
       [[ "$response" == *"$expected"* ]]; then
      printf '%s served %s\n' "$ns" "$expected"
      return 0
    fi
    sleep 2
  done
  cat "$log" >&2
  echo "Expected page not served: $ns $expected" >&2
  return 1
)

check_page demo-dev 'dev release 1' 18080
check_page demo-prod 'prod release 1' 18082

# Commit a change only in dev and verify the production overlay stays unchanged.
printf '<!doctype html><html lang="en"><meta charset="utf-8"><h1>dev release 2</h1></html>\n' > "$page"
git -C "$working" add manifests
git -C "$working" commit -qm "CI: update dev site"
git -C "$working" push
./scripts/wait-revision.sh dev "$(git -C "$working" rev-parse HEAD)"
check_page demo-dev 'dev release 2' 18080
check_page demo-prod 'prod release 1' 18082

# Introduce drift in the dedicated lab; Argo CD should restore the declared replica count.
k -n demo-dev scale deployment/web --replicas=3
k -n demo-dev wait --for=jsonpath='{.spec.replicas}'=1 deployment/web --timeout=180s
k -n demo-dev rollout status deployment/web --timeout=180s

# Undo the release in Git, rather than changing the live Deployment directly.
git -C "$working" revert --no-edit HEAD
git -C "$working" push
./scripts/wait-revision.sh dev "$(git -C "$working" rev-parse HEAD)"
check_page demo-dev 'dev release 1' 18080
check_page demo-prod 'prod release 1' 18082
