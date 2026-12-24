#!/usr/bin/env bash
# Non-mutating diagnostics for the dedicated lab. No repository credentials printed.
set -u
k() { kubectl --context kind-gitops-lab "$@"; }
k -n argocd get applications -o wide || true
k -n argocd get applications -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{range .status.conditions[*]}{.type}{": "}{.message}{"\n"}{end}{.status.operationState.message}{"\n"}{end}' || true
k -n argocd get appproject demo -o yaml || true
k get pods,deployments -A || true
k -n argocd get services,endpointslices,networkpolicies || true
k -n argocd logs statefulset/argocd-application-controller --tail=150 || true
k -n argocd logs deployment/argocd-repo-server --tail=150 || true
k -n argocd logs deployment/gitops-lab-repo --tail=100 || true
k -n argocd logs deployment/gitops-lab-repo --previous --tail=100 || true
k get events -A --sort-by=.metadata.creationTimestamp | tail -60 || true
