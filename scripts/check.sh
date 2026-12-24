#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
python3 -m unittest discover -s tests -v
for script in scripts/*.sh; do bash -n "$script"; done
for env in dev prod; do kubectl kustomize "manifests/overlays/$env" >/dev/null; done
echo "Both environment overlays rendered."
