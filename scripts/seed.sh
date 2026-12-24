#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
umask 022
if [[ -d .lab/working/.git && -d .lab/repos/demo.git ]]; then
    echo "Local Git repository already exists."
    exit 0
fi
if [[ -e .lab/working || -e .lab/repos/demo.git ]]; then
    echo "Incomplete local lab repository. Inspect .lab before continuing." >&2
    exit 1
fi
mkdir -p .lab/working .lab/repos
git init -q --bare -b main .lab/repos/demo.git
git init -q -b main .lab/working
cp -R manifests .lab/working/
(
  cd .lab/working
  git config user.name "GitOps lab"
  git config user.email "gitops-lab@example.invalid"
  git add manifests
  git commit -qm "Initial demo manifests"
  git remote add origin ../repos/demo.git
  git push -q -u origin main
)
