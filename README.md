# Integration Hub Service

Enterprise integration reference implementation based on:

- Red Hat build of Quarkus + Apache Camel
- Red Hat build of Kafka
- Red Hat build of Keycloak
- Red Hat 3scale
- OpenShift Pipelines + OpenShift GitOps

This repository is now the **application + CI repository**.
Deployment manifests are managed in a separate GitOps repository:

- `https://github.com/arencloud/integration-hub-service-gitops.git`

## Repositories and responsibilities

- `integration-hub-service` (this repo)
  - Java/Camel source code
  - demo systems source code
  - Tekton pipeline definitions
  - bootstrap/render scripts
- `integration-hub-service-gitops`
  - all deployable manifests (`platform/apps`, `platform/namespaces`, `platform/3scale`, `platform/gitops`)
  - Argo CD source of truth
  - image tag updates from `update-gitops` task

## End-to-End Visualization

```mermaid
flowchart LR
    C[Client] -->|JWT| T[3scale APIcast]
    T --> I[Integration Hub<br/>Quarkus + Camel]
    I -->|Kafka topics| K[(Red Hat Build of Kafka)]
    K --> R1[Route #1]
    K --> R2[Route #2]
    K --> R3[Route #3]
    R1 -->|JDBC proc| O[OCIPI]
    R2 -->|SOAP + Basic Auth| D[D7I]
    R3 -->|OAuth2 + REST| E[EHURT]
    R1 --> S[(Status Store)]
    R2 --> S
    R3 --> S
    I -->|status API| T
    T <--> KC[Red Hat Build of Keycloak]
```

```mermaid
sequenceDiagram
    participant Dev as Developer
    participant Git as App Repo
    participant Trg as Tekton Trigger
    participant CI as Tekton Pipeline
    participant Q as Quay
    participant G as GitOps Repo
    participant Argo as OpenShift GitOps
    participant App as Runtime Namespaces

    Dev->>Git: push to main
    Git->>Trg: webhook event
    Trg->>CI: create PipelineRun
    CI->>CI: test + package
    CI->>Q: build/push image
    CI->>G: update kustomize image tag
    Argo->>G: watch/sync
    Argo->>App: rollout updated deployment
```

## Project layout (this repo)

- `apps/integration-hub-service`: main Quarkus/Camel integration app
- `demo-systems/d7i-soap-service`: SOAP/WSDL target app
- `demo-systems/ehurt-service`: REST target app
- `demo-systems/ocipi-service`: OCIPI viewer app
- `platform/tekton`: CI pipeline resources
- `platform/scripts`: bootstrap and render tooling
- `platform/camel-onboarding`: code-first and Kaoto assets
- `demo`: local docker-compose demo

## Maven repository policy

All Java builds are expected to resolve through your Nexus proxy:

- `https://repo.apps.cl01.arencloud.com/repository/redhat-ga-plus`

Credentials are provided by env vars:

- `ARENCLOUD_MAVEN_USERNAME`
- `ARENCLOUD_MAVEN_PASSWORD`

## Local development

### Build/test a service

```bash
cd apps/integration-hub-service
export ARENCLOUD_MAVEN_USERNAME=<user>
export ARENCLOUD_MAVEN_PASSWORD=<password>
mvn -ntp clean test
```

### Run Integration Hub locally

```bash
cd apps/integration-hub-service
export ARENCLOUD_MAVEN_USERNAME=<user>
export ARENCLOUD_MAVEN_PASSWORD=<password>
mvn -ntp quarkus:dev
```

### Run full local demo

```bash
./demo/run-all.sh
```

See full local guide: `demo/README.md`.

## OpenShift operation (high level)

1. Keep both repositories cloned side-by-side (example):

```bash
git clone https://github.com/arencloud/integration-hub-service.git
git clone https://github.com/arencloud/integration-hub-service-gitops.git
```
2. Run bootstrap from this repo:

```bash
./platform/scripts/bootstrap-e2e.sh
```

3. Trigger pipelines (examples or webhook/eventlistener).
4. Validate Argo CD sync and workloads.

Detailed platform runbook: `platform/README.md`.

## API quick use

Main endpoints on Integration Hub:

- `POST /api/integration/dispatch/{target}`
- `POST /api/integration/dispatch-sync/{target}`
- `POST /api/integration/route-status`
- `GET /api/integration/status/{correlationId}`
- `GET /api/integration/status/{correlationId}/latest`

Targets: `ocipi`, `d7i`, `ehurt`.

## Troubleshooting highlights

- If `build-push` fails pulling OpenShift builder image: re-run bootstrap to refresh `registry-auth-secret`.
- If `update-gitops` fails path lookup: ensure pipeline is using GitOps repo URL and task version from current `main`.
- If 3scale route returns `No Mapping Rule matched` or `404`: ensure mapping rules exist and APIcast config is redeployed.
