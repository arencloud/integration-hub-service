# Camel Integration Onboarding (Kaoto plugin)

Use this path when teams design routes visually with Kaoto.

## Workflow

1. Open Kaoto plugin in OpenShift developer tooling.
2. Import `integration-hub-kaoto.integration.yaml` as a starter flow.
3. Edit processors/endpoints visually.
4. Export/update Integration YAML in this folder.
5. Commit to Git; GitOps deploys it into `camel-integration-ns`.

## Notes

- This uses Camel K `Integration` CRs.
- Keep service DNS names namespace-qualified.
- Keep any target credentials in `Secret` resources, not inline in flow.
