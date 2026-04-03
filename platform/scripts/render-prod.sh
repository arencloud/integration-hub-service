#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENV_FILE="${1:-$ROOT_DIR/platform/env/prod.env}"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Env file not found: $ENV_FILE" >&2
  exit 1
fi

# shellcheck disable=SC1090
source "$ENV_FILE"

GITOPS_LOCAL_PATH="${GITOPS_LOCAL_PATH:-$(cd "$ROOT_DIR/.." && pwd)/integration-hub-service-gitops}"

require() {
  local name="$1"
  if [[ -z "${!name:-}" ]]; then
    echo "Missing required variable in env file: $name" >&2
    exit 1
  fi
}

require GIT_REPO_URL
require GITOPS_REPO_URL
require QUAY_ORG
require THREESCALE_PROVIDER_ACCOUNT_NAME
require KEYCLOAK_ISSUER_ENDPOINT

DEFAULT_SCANNER_TYPE="${DEFAULT_SCANNER_TYPE:-trivy}"
DEFAULT_TRIVY_SEVERITY="${DEFAULT_TRIVY_SEVERITY:-CRITICAL}"

if [[ "$DEFAULT_SCANNER_TYPE" != "trivy" && "$DEFAULT_SCANNER_TYPE" != "acs" ]]; then
  echo "DEFAULT_SCANNER_TYPE must be 'trivy' or 'acs'" >&2
  exit 1
fi

escape_sed_regex() {
  # Escape literal text for sed search pattern.
  printf '%s' "$1" | sed -e 's/[.[\*^$()+?{}|\\/]/\\&/g'
}

escape_sed_replacement() {
  # Escape replacement metacharacters for sed replacement text.
  printf '%s' "$1" | sed -e 's/[&\\/]/\\&/g'
}

replace_in_file() {
  local file="$1"
  local pattern="$2"
  local replacement="$3"
  sed -i "s|$(escape_sed_regex "$pattern")|$(escape_sed_replacement "$replacement")|g" "$file"
}

if [[ ! -d "$GITOPS_LOCAL_PATH/.git" ]]; then
  echo "GITOPS_LOCAL_PATH is not a git repository: $GITOPS_LOCAL_PATH" >&2
  exit 1
fi

# 1) Replace Git repo placeholders
while IFS= read -r -d '' file; do
  replace_in_file "$file" 'https://github.com/your-org/integration-hub-service.git' "$GIT_REPO_URL"
done < <(find "$ROOT_DIR/platform/tekton/examples" -type f -name '*.yaml' -print0)

# 1b) Replace GitOps repo placeholders
while IFS= read -r -d '' file; do
  replace_in_file "$file" 'https://github.com/your-org/integration-hub-service-gitops.git' "$GITOPS_REPO_URL"
done < <(find "$GITOPS_LOCAL_PATH/platform/gitops" "$ROOT_DIR/platform/tekton/examples" "$ROOT_DIR/platform/tekton/base/triggers" "$ROOT_DIR/platform/tekton/base/pipelines" -type f -name '*.yaml' -print0)

# 2) Replace quay org placeholders
while IFS= read -r -d '' file; do
  replace_in_file "$file" 'quay.io/your-org/' "quay.io/${QUAY_ORG}/"
  replace_in_file "$file" 'quay.io/arencloud/' "quay.io/${QUAY_ORG}/"
done < <(find "$GITOPS_LOCAL_PATH/platform/apps" "$ROOT_DIR/platform/tekton" -type f -name '*.yaml' -print0)

# 3) Replace 3scale provider account and keycloak issuer
replace_in_file "$GITOPS_LOCAL_PATH/platform/3scale/base/backend.yaml" 'name: 3scale-provider-account' "name: ${THREESCALE_PROVIDER_ACCOUNT_NAME}"
replace_in_file "$GITOPS_LOCAL_PATH/platform/3scale/base/product.yaml" 'name: 3scale-provider-account' "name: ${THREESCALE_PROVIDER_ACCOUNT_NAME}"
replace_in_file "$GITOPS_LOCAL_PATH/platform/3scale/base/activedoc.yaml" 'name: 3scale-provider-account' "name: ${THREESCALE_PROVIDER_ACCOUNT_NAME}"
replace_in_file "$GITOPS_LOCAL_PATH/platform/3scale/base/mapping-rule.yaml" 'name: 3scale-provider-account' "name: ${THREESCALE_PROVIDER_ACCOUNT_NAME}"
replace_in_file "$GITOPS_LOCAL_PATH/platform/3scale/base/product.yaml" 'https://keycloak.example.com/realms/integration' "$KEYCLOAK_ISSUER_ENDPOINT"

# 4) Scanner defaults in eventlistener and PipelineRun examples
replace_in_file "$ROOT_DIR/platform/tekton/base/triggers/eventlistener.yaml" 'value: "trivy"' "value: \"${DEFAULT_SCANNER_TYPE}\""
replace_in_file "$ROOT_DIR/platform/tekton/base/triggers/eventlistener.yaml" 'value: "CRITICAL"' "value: \"${DEFAULT_TRIVY_SEVERITY}\""

while IFS= read -r -d '' file; do
  replace_in_file "$file" 'value: trivy' "value: ${DEFAULT_SCANNER_TYPE}"
  replace_in_file "$file" 'value: CRITICAL' "value: ${DEFAULT_TRIVY_SEVERITY}"
done < <(find "$ROOT_DIR/platform/tekton/examples" -type f -name '*.yaml' -print0)

echo "Render complete using $ENV_FILE"
echo "Review app repo changes with: git diff -- platform/"
echo "Review GitOps repo changes with: git -C \"$GITOPS_LOCAL_PATH\" diff -- platform/"
