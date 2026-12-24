"""Create a kind config mounting only the disposable Git repository directory."""
import json
from pathlib import Path
import sys

if len(sys.argv) != 2:
    raise SystemExit("usage: python3 scripts/kind-config.py LAB_REPOS_DIR")
repos = Path(sys.argv[1]).resolve(strict=True)
if not repos.is_dir():
    raise SystemExit("Expected a repository directory")
print(json.dumps({
    "kind": "Cluster",
    "apiVersion": "kind.x-k8s.io/v1alpha4",
    "nodes": [{
        "role": "control-plane",
        "extraMounts": [{
            "hostPath": str(repos),
            "containerPath": "/gitops-lab-repos",
            "readOnly": True,
        }],
    }],
}, indent=2))
