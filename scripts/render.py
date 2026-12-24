"""Print the AppProject and Applications for a Git repository."""
import argparse
import json


def resources(repo, revision):
    namespace = "argocd"
    project = {
        "apiVersion": "argoproj.io/v1alpha1",
        "kind": "AppProject",
        "metadata": {"name": "demo", "namespace": namespace},
        "spec": {
            "sourceRepos": [repo],
            "destinations": [
                {"server": "https://kubernetes.default.svc", "namespace": f"demo-{env}"}
                for env in ("dev", "prod")
            ],
            "clusterResourceWhitelist": [],
            "namespaceResourceWhitelist": [
                {"group": "apps", "kind": "Deployment"},
                {"group": "", "kind": "Service"},
                {"group": "", "kind": "ConfigMap"},
            ],
        },
    }
    apps = []
    for env in ("dev", "prod"):
        apps.append({
            "apiVersion": "argoproj.io/v1alpha1",
            "kind": "Application",
            "metadata": {"name": f"demo-{env}", "namespace": namespace},
            "spec": {
                "project": "demo",
                "source": {"repoURL": repo, "targetRevision": revision,
                           "path": f"manifests/overlays/{env}"},
                "destination": {"server": "https://kubernetes.default.svc", "namespace": f"demo-{env}"},
                "syncPolicy": {"automated": {"prune": True, "selfHeal": True, "allowEmpty": False},
                               "syncOptions": ["PruneLast=true"]},
            },
        })
    return {"apiVersion": "v1", "kind": "List", "items": [project, *apps]}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", required=True)
    parser.add_argument("--revision", default="main")
    args = parser.parse_args()
    print(json.dumps(resources(args.repo, args.revision), indent=2))
