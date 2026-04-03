# Camel Integration Onboarding (Code-based)

Use this path when integration teams implement routes directly in Java/Camel Quarkus.

## Steps

1. Create a new route class in `apps/integration-hub-service/src/main/java/com/redhat/integrationhub/routes`.
2. Add endpoint and auth properties in `apps/integration-hub-service/src/main/resources/application.properties`.
3. Add tests under `apps/integration-hub-service/src/test/java`.
4. Commit changes to Git; OpenShift Pipelines builds/tests/scans and updates Kustomize image tag.
5. OpenShift GitOps (Argo CD) syncs changes automatically.

## Namespace model

- Main Camel Quarkus app: `integration-hub-ns`
- Optional dedicated Camel K integrations: `camel-integration-ns`
