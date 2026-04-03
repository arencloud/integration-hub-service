# Platform Runbook (App + CI Repo)

This folder contains **platform automation owned by the application repository**:

- Tekton CI resources (`platform/tekton`)
- bootstrap and render scripts (`platform/scripts`)
- environment template (`platform/env/prod.env.example`)
- Camel onboarding assets (`platform/camel-onboarding`)

It does **not** contain deployable GitOps manifests anymore.
Those live in the separate GitOps repository.

## End-to-End Visualization

```mermaid
flowchart TD
    A[bootstrap-e2e.sh] --> B[Render env placeholders]
    B --> C[Apply namespaces]
    C --> D[Apply Tekton stack]
    D --> E[Create CI/runtime secrets]
    E --> F[Apply Argo root app]
    F --> G[Argo syncs GitOps manifests]
    G --> H[Apps deployed by namespace]
```

```mermaid
flowchart LR
    W[Webhook/EventListener] --> P[app-ci-cd-pipeline]
    P --> T[test]
    T --> PKG[package]
    PKG --> BP[build-push]
    BP --> VS[vulnerability scan]
    VS --> UG[update-gitops]
    UG --> AR[Argo sync]
    AR --> DEP[OpenShift deployment update]
```

## 1. Required repository layout

Keep both repositories side by side:

```text
<your-working-directory>/
  integration-hub-service/
  integration-hub-service-gitops/
```

Clone example:

```bash
git clone https://github.com/arencloud/integration-hub-service.git
git clone https://github.com/arencloud/integration-hub-service-gitops.git
```

## 2. Required operators and cluster capabilities

- OpenShift Pipelines
- OpenShift GitOps
- Red Hat Integration - 3scale
- Camel K operator (if Kaoto/Camel K onboarding path is used)

Quick checks:

```bash
oc get crd | grep -E 'tekton.dev|triggers.tekton.dev'
oc get crd | grep capabilities.3scale.net
oc -n openshift-gitops get pods
oc -n openshift-operators get pods | grep -Ei 'pipelines|tekton'
```

## 3. Config model

`bootstrap-e2e.sh` writes and uses `platform/env/prod.env`.

Key variables:

- `GIT_REPO_URL`: source code repo for build/test clone
- `GITOPS_REPO_URL`: remote GitOps repo URL for `update-gitops`
- `GITOPS_LOCAL_PATH`: local path to cloned GitOps repo used for rendering and apply
- `QUAY_ORG`: quay image namespace/org
- `THREESCALE_PROVIDER_ACCOUNT_NAME`
- `KEYCLOAK_ISSUER_ENDPOINT`

## 4. One-command bootstrap

```bash
./platform/scripts/bootstrap-e2e.sh
```

What it does:

1. prompts for repo, registry, maven, git, runtime secret inputs
2. renders placeholders in this repo and GitOps repo
3. applies namespaces from GitOps repo
4. applies Tekton stack from this repo
5. creates/updates CI secrets
6. creates runtime secrets in app namespaces
7. applies Argo root app from GitOps repo
8. optionally applies 3scale resources
9. optionally triggers all sample PipelineRuns

Dry run:

```bash
./platform/scripts/bootstrap-e2e.sh --dry-run
```

## 5. Security and credentials handling

### 5.1 Maven credentials

Stored in `maven-repo-credentials` secret and used by Tekton tasks.

### 5.2 Git push credentials

Stored in `gitops-push-secret` and used by `task-update-kustomize-image`.

### 5.3 Registry auth

`registry-auth-secret` is generated with:

- Quay robot auth (`quay.io`)
- fresh internal OpenShift registry auth built from `oc create token app-ci-bot`

This avoids stale dockercfg issues and fixes rootless S2I auth failures.

## 6. Pipeline behavior

Pipeline: `app-ci-cd-pipeline`

Stages:

1. clone app source
2. resolve app version / image tag
3. generate maven settings
4. test
5. rootless S2I build + push
6. vulnerability scan
7. update image tag in GitOps repo
8. optional 3scale onboarding

Image tags format:

- `<pom-version>-<git-short-sha>`

## 7. Manual operations

### 7.1 Render

```bash
./platform/scripts/render-prod.sh platform/env/prod.env
```

### 7.2 Apply Tekton

```bash
oc -n ci-pipelines-ns apply -k platform/tekton/base
```

### 7.3 Run example PipelineRuns

Before creating sample PipelineRuns, ensure `gitops-repo-url` resolves to your real GitOps repo URL (render does this).

```bash
oc create -f platform/tekton/examples/pipelinerun-integration-hub.yaml
oc create -f platform/tekton/examples/pipelinerun-d7i.yaml
oc create -f platform/tekton/examples/pipelinerun-ehurt.yaml
oc create -f platform/tekton/examples/pipelinerun-ocipi-viewer.yaml
```

### 7.4 Monitor

```bash
oc -n ci-pipelines-ns get pipelineruns
oc -n ci-pipelines-ns get taskruns
oc -n ci-pipelines-ns logs -f pipelinerun/<run-name>
oc -n openshift-gitops get applications
```

## 8. Typical troubleshooting

### 8.1 `build-push` fails pulling builder image

Cause: invalid internal registry auth in `registry-auth-secret`.

Fix:

- rerun bootstrap, or recreate `registry-auth-secret` using fresh SA token.

### 8.2 `update-gitops` points to app repo

Cause: outdated task definition or Argo sync lag.

Fix:

- ensure `task-update-kustomize-image` uses isolated `repo-gitops` directory
- verify Argo app `ci-tekton-stack` synced latest revision

### 8.3 3scale route returns `404` or `No Mapping Rule matched`

Cause: mapping rules not present (common when MappingRule CRD is not installed).

Fix:

- ensure mapping rules through 3scale CRD or 3scale Admin API
- deploy APIcast config after rule changes

## 9. Kaoto / Camel onboarding

Code-first and Kaoto assets are under:

- `platform/camel-onboarding/code`
- `platform/camel-onboarding/kaoto`

Use Kaoto only for integration definitions; deploy manifests stay in GitOps repo.
