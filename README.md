# GitOps with Argo CD

A local cluster with two environments, one Git repository and Argo CD watching the desired deployment state. The example application is an NGINX page so the changes in Git are easy to see.

```text
local working clone --> local bare Git repo --> read-only Git HTTP server
                                                      |
                                              Argo CD reconciles
                                                      |
                                        +-------------+-------------+
                                        v                           v
                                 demo-dev (1 replica)        demo-prod (2 replicas)
```

There is no paid cluster or hosted Git account involved. Argo CD uses the same smart HTTP Git protocol it would use with a hosted repository.

## Prerequisites

- Docker Engine or Docker Desktop, with approximately 4 GB RAM available for the cluster
- kind, kubectl, Git, Python 3 and Bash
- Internet access to pull images and the pinned Argo CD release manifest

On Windows use WSL with the Docker Desktop integration. Run the scripts from that Linux shell. Check that `kind create cluster` works before running the full lab.

## Run the example

```bash
./scripts/up.sh
```

This creates a dedicated kind cluster named `gitops-lab`, two application namespaces and Argo CD v3.6.7. It seeds a local bare repository and a working clone in `.lab/`. The read-only Git HTTP service runs inside the kind cluster. Only the disposable `.lab/repos` directory is mounted read-only into the kind node and the Git pod; the app manifests are never copied to a second Git server. It has no host port, restricts ingress to Argo CD's repository server and refuses HTTP pushes. Push changes from the local working clone to the bare repository on disk.

The script installs Argo CD, confirms its repo-server can resolve the local branch via the internal Kubernetes service, creates an AppProject scoped to the two application namespaces, then deploys both Kustomize overlays and waits for them to be healthy and synced. It refuses to adopt an existing cluster with the same name that was not created by this checkout.

```bash
kubectl --context kind-gitops-lab -n argocd get applications
kubectl --context kind-gitops-lab -n demo-dev get deploy,pods,svc
kubectl --context kind-gitops-lab -n demo-prod get deploy,pods,svc
```

In one terminal:

```bash
kubectl --context kind-gitops-lab -n argocd port-forward svc/argocd-server 8081:443
```

Open https://127.0.0.1:8081. Argo CD uses a locally generated TLS certificate; your browser may show a warning. Retrieve its initial password for the `admin` account:

```bash
kubectl --context kind-gitops-lab -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo
```

Keep the UI on loopback. Never copy this password into Git or share the port publicly.

In another terminal, forward the development app:

```bash
kubectl --context kind-gitops-lab -n demo-dev port-forward svc/web 8080:80
```

Visit http://127.0.0.1:8080. For production, use namespace `demo-prod` and local port 8082 instead.

## Deploy a change through Git

The .lab working clone is the live Git source for this lab. The root manifests are the reusable seed; editing them after seeding will not modify the live repository automatically.

From the repository root:

```bash
printf '<!doctype html><html lang="en"><meta charset="utf-8"><h1>dev release 2</h1></html>\n' \
  > .lab/working/manifests/overlays/dev/index.html
git -C .lab/working add manifests
git -C .lab/working commit -m "Update dev site"
git -C .lab/working push
./scripts/wait-revision.sh dev "$(git -C .lab/working rev-parse HEAD)"
```

Argo CD will update the development application from Git. Kustomize gives the changed ConfigMap a new hash, and updates the Deployment so the new page is loaded during rollout. The production page is unchanged. The wait script requests a hard refresh to avoid waiting for repository cache expiration; Argo CD also checks for changes periodically.

Port-forwarding to a service selects a pod. If it exits during a rollout, restart the port-forward command.

## Failure and recovery exercises

### Manual drift

```bash
kubectl --context kind-gitops-lab -n demo-dev scale deployment/web --replicas=3
kubectl --context kind-gitops-lab -n demo-dev get deployment web --watch
```

Argo CD's self-healing reconciles the live Deployment back to the one replica declared in Git. Stop the watch with Ctrl+C. Record the actual convergence time and confirm the replicas return to one.

### Bad release and Git rollback

This injects a bad readiness probe into the dev overlay only:

```bash
cat >> .lab/working/manifests/overlays/dev/kustomization.yaml <<'YAML'
patches:
  - target:
      kind: Deployment
      name: web
    patch: |-
      - op: replace
        path: /spec/template/spec/containers/0/readinessProbe/httpGet/path
        value: /does-not-exist
YAML
git -C .lab/working add manifests
git -C .lab/working commit -m "Inject a bad readiness probe"
git -C .lab/working push
kubectl --context kind-gitops-lab -n argocd annotate application demo-dev \
  argocd.argoproj.io/refresh=hard --overwrite
```

Observe the dev app in Argo CD and watch the Deployment. The new pod does not become ready. The deployment uses the default rolling-update strategy, so the old ready replica remains when resources allow. A failed rollout is not the same as a complete service outage.

```bash
kubectl --context kind-gitops-lab -n demo-dev rollout status deployment/web --timeout=120s
kubectl --context kind-gitops-lab -n demo-dev get pods
```

The rollout status command is expected to fail after the deadline, once Argo CD has applied the bad revision. Restore the desired state by reverting the bad commit rather than running `kubectl rollout undo`; Git remains the source of truth:

```bash
git -C .lab/working revert --no-edit HEAD
git -C .lab/working push
./scripts/wait-revision.sh dev "$(git -C .lab/working rev-parse HEAD)"
```

Verify that the application is healthy and the intended page is served. Production should still be healthy.

## Reuse it

Replace `manifests/base/` with deployment, service and configuration manifests for your application. Set its image, service port, health checks and resource requests to match the app. Keep environment-specific settings under `manifests/overlays/`; never put plain credentials there.

Use a public, read-only remote instead of the lab Git server if you already host the repository:

```bash
GIT_REPO_URL=https://github.com/your-org/your-manifests.git GIT_REVISION=main ./scripts/up.sh
```

That remote must contain the same overlay layout. For a private source configure Argo CD's repository credentials separately; do not embed a token in a URL or manifest. Render the application resources independently with:

```bash
python3 scripts/render.py --repo https://github.com/your-org/your-manifests.git --revision main
```

Add allowed resource kinds to the generated AppProject only if required. This template currently permits Deployments, Services and ConfigMaps in two namespaces, but not cluster-scoped resources. For setup failures, run `./scripts/diagnose.sh` before removing the lab to see application conditions, controller and repo-server logs. The lab has automatic sync and pruning enabled for both environments to demonstrate reconciliation. Review production changes separately and restrict who can merge into the tracked revision. In a real multi-tenant setup, also use authenticated Git hosting, protected branches, RBAC, TLS and namespace/network policies.

## Checks

```bash
./scripts/check.sh
```

This checks Bash scripts, exercises real Git clone, fetch and rejection of HTTP pushes against the bundled server, validates the application resource rendering, and renders both Kustomize overlays with kubectl. For a Python/Git-only environment use:

```bash
python3 -m unittest discover -s tests -v
```

The live checks are the `up.sh` sync waits, serving both pages and observing the drift and rollback exercises above. Do not treat static checks as evidence of a successful cluster deployment.

The automated live check starts from the original local lab and tests Git-driven updates, environment isolation, replica drift and Git revert. It creates two commits in the disposable lab clone:

```bash
./scripts/up.sh
./tests/live.sh
./scripts/down.sh
```

GitHub Actions runs the Git transport and Kustomize checks on pushes and pull requests. A push to `main` or a manual **Verify GitOps lab** workflow run also starts the local kind lab and executes the live check. It uses the runner's Docker Engine and no cloud credentials. See the Actions run for the actual result.

## Clean up

```bash
./scripts/down.sh
```

This removes the owned kind cluster, including the internal Git service. Local Git history remains in `.lab/`; remove that directory manually only if you want to discard lab commits and start fresh.

## References

- [Argo CD getting started](https://argo-cd.readthedocs.io/en/stable/getting_started/)
- [Automated sync, pruning and self-healing](https://argo-cd.readthedocs.io/en/stable/user-guide/auto_sync/)
- [AppProject permissions](https://argo-cd.readthedocs.io/en/stable/user-guide/projects/)
- [Kustomize](https://kubernetes.io/docs/tasks/manage-kubernetes-objects/kustomization/)
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/)
- [Git HTTP backend](https://git-scm.com/docs/git-http-backend)
