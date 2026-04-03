#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENV_FILE="$ROOT_DIR/platform/env/prod.env"
DRY_RUN=false
DEFAULT_GITOPS_LOCAL_PATH="$(cd "$ROOT_DIR/.." && pwd)/integration-hub-service-gitops"

if [[ "${1:-}" == "--dry-run" ]]; then
  DRY_RUN=true
fi

require_cmd() {
  local cmd="$1"
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Missing required command: $cmd" >&2
    exit 1
  fi
}

run_cmd() {
  if $DRY_RUN; then
    echo "[dry-run] $*"
  else
    eval "$@"
  fi
}

prompt() {
  local var="$1"
  local text="$2"
  local default="${3:-}"
  local answer
  if [[ -n "$default" ]]; then
    read -r -p "$text [$default]: " answer || true
    if [[ -z "$answer" ]]; then
      answer="$default"
    fi
  else
    while true; do
      read -r -p "$text: " answer || true
      if [[ -n "$answer" ]]; then
        break
      fi
      echo "Value is required."
    done
  fi
  printf -v "$var" '%s' "$answer"
}

prompt_secret() {
  local var="$1"
  local text="$2"
  local answer
  while true; do
    read -r -s -p "$text: " answer || true
    echo
    if [[ -n "$answer" ]]; then
      break
    fi
    echo "Value is required."
  done
  printf -v "$var" '%s' "$answer"
}

prompt_yes_no() {
  local var="$1"
  local text="$2"
  local default="${3:-y}"
  local answer
  while true; do
    read -r -p "$text [y/n, default: $default]: " answer || true
    answer="${answer:-$default}"
    case "${answer,,}" in
      y|yes) printf -v "$var" '%s' "yes"; return ;;
      n|no) printf -v "$var" '%s' "no"; return ;;
      *) echo "Please answer y or n." ;;
    esac
  done
}

load_default_from_env() {
  local key="$1"
  if [[ -f "$ENV_FILE" ]]; then
    awk -F= -v k="$key" '$1==k{print substr($0,index($0,"=")+1)}' "$ENV_FILE" | tail -n1
  fi
}

require_cmd oc
require_cmd git
require_cmd bash
require_cmd jq
require_cmd curl

check_tekton_apis() {
  local missing=()
  local crd
  local required_crds=(
    "pipelines.tekton.dev"
    "tasks.tekton.dev"
    "eventlisteners.triggers.tekton.dev"
    "triggerbindings.triggers.tekton.dev"
    "triggertemplates.triggers.tekton.dev"
  )

  for crd in "${required_crds[@]}"; do
    if ! oc get crd "$crd" >/dev/null 2>&1; then
      missing+=("$crd")
    fi
  done

  if [[ "${#missing[@]}" -gt 0 ]]; then
    echo >&2
    echo "Tekton CRDs are missing in the cluster:" >&2
    printf '  - %s\n' "${missing[@]}" >&2
    echo >&2
    echo "OpenShift Pipelines operator is not fully installed/ready for this cluster context." >&2
    echo "Run these checks, then rerun this bootstrap script:" >&2
    echo "  oc get crd | grep -E 'tekton.dev|triggers.tekton.dev'" >&2
    echo "  oc get subscription -A | grep -i pipelines" >&2
    echo "  oc get csv -A | grep -i pipelines" >&2
    echo "  oc get pods -n openshift-operators | grep -Ei 'tekton|pipelines'" >&2
    echo >&2
    exit 1
  fi
}

wait_for_tekton_api_discovery() {
  local timeout_seconds=180
  local start now elapsed
  start="$(date +%s)"

  echo "Waiting for Tekton API discovery to be ready (up to ${timeout_seconds}s)..."
  while true; do
    if oc api-resources --api-group=tekton.dev 2>/dev/null | grep -q '^pipelines[[:space:]]' \
      && oc api-resources --api-group=tekton.dev 2>/dev/null | grep -q '^tasks[[:space:]]' \
      && oc api-resources --api-group=triggers.tekton.dev 2>/dev/null | grep -q '^eventlisteners[[:space:]]' \
      && oc api-resources --api-group=triggers.tekton.dev 2>/dev/null | grep -q '^triggerbindings[[:space:]]' \
      && oc api-resources --api-group=triggers.tekton.dev 2>/dev/null | grep -q '^triggertemplates[[:space:]]'; then
      echo "Tekton APIs are discoverable."
      return 0
    fi

    now="$(date +%s)"
    elapsed=$((now - start))
    if (( elapsed >= timeout_seconds )); then
      echo "Tekton CRDs exist but API discovery is still not ready after ${timeout_seconds}s." >&2
      echo "Try again in 1-2 minutes, or check API availability:" >&2
      echo "  oc api-resources --api-group=tekton.dev" >&2
      echo "  oc api-resources --api-group=triggers.tekton.dev" >&2
      exit 1
    fi
    sleep 5
  done
}

check_3scale_apis() {
  local missing=()
  local crd
  local required_crds=(
    "backends.capabilities.3scale.net"
    "products.capabilities.3scale.net"
    "activedocs.capabilities.3scale.net"
  )

  for crd in "${required_crds[@]}"; do
    if ! oc get crd "$crd" >/dev/null 2>&1; then
      missing+=("$crd")
    fi
  done

  if [[ "${#missing[@]}" -gt 0 ]]; then
    echo >&2
    echo "3scale required CRDs are missing in the cluster:" >&2
    printf '  - %s\n' "${missing[@]}" >&2
    echo "Verify 3scale operator health, then rerun bootstrap." >&2
    echo "  oc get crd | grep capabilities.3scale.net" >&2
    echo "  oc get subscription -A | grep -i 3scale" >&2
    echo "  oc get csv -A | grep -i 3scale" >&2
    exit 1
  fi

  if [[ -f "$GITOPS_LOCAL_PATH/platform/3scale/base/mapping-rule.yaml" ]] && ! oc get crd mappingrules.capabilities.3scale.net >/dev/null 2>&1; then
    echo "Notice: MappingRule CRD is not installed in this cluster; mapping-rule.yaml is skipped by kustomization."
  fi
}

validate_3scale_bundle() {
  oc -n integration-hub-ns apply -k "$GITOPS_LOCAL_PATH/platform/3scale/base" --dry-run=server >/dev/null
}

ensure_3scale_oidc_mapping() {
  local ns="integration-hub-ns"
  local provider_secret="$THREESCALE_PROVIDER_ACCOUNT_NAME"
  local runtime_secret="integration-hub-runtime"
  local product_name="integration-hub-product"
  local account_org="integration-hub-dev"

  local admin_url token product_id client_id
  admin_url="$(oc -n "$ns" get secret "$provider_secret" -o jsonpath='{.data.adminURL}' 2>/dev/null | base64 -d || true)"
  token="$(oc -n "$ns" get secret "$provider_secret" -o jsonpath='{.data.token}' 2>/dev/null | base64 -d || true)"
  product_id="$(oc -n "$ns" get product "$product_name" -o jsonpath='{.status.productId}' 2>/dev/null || true)"
  client_id="$(oc -n "$ns" get secret "$runtime_secret" -o jsonpath='{.data.KEYCLOAK_CLIENT_ID}' 2>/dev/null | base64 -d || true)"

  if [[ -z "$admin_url" || -z "$token" || -z "$product_id" || -z "$client_id" ]]; then
    echo "Warning: cannot ensure 3scale OIDC mapping (missing adminURL/token/productId/clientId)." >&2
    return 0
  fi

  local plans_json plan_id
  plans_json="$(curl -sk "${admin_url}/admin/api/services/${product_id}/application_plans.json?access_token=${token}")"
  plan_id="$(echo "$plans_json" | jq -r '.plans[0].application_plan.id // .plans[0].plan.id // empty')"
  if [[ -z "$plan_id" ]]; then
    local create_plan_json
    create_plan_json="$(curl -sk -X POST "${admin_url}/admin/api/services/${product_id}/application_plans.json" \
      -d "access_token=${token}" \
      --data-urlencode "name=default" \
      --data-urlencode "system_name=default")"
    plan_id="$(echo "$create_plan_json" | jq -r '.application_plan.id // .plan.id // empty')"
  fi
  if [[ -z "$plan_id" ]]; then
    echo "Warning: failed to resolve/create 3scale application plan for product ${product_name}." >&2
    return 0
  fi

  curl -sk -X PUT "${admin_url}/admin/api/services/${product_id}/application_plans/${plan_id}/publish.json" \
    -d "access_token=${token}" >/dev/null || true

  local accounts_json account_id
  accounts_json="$(curl -sk "${admin_url}/admin/api/accounts.json?access_token=${token}&per_page=500")"
  account_id="$(echo "$accounts_json" | jq -r --arg org "$account_org" '.accounts[]?.account | select(.org_name==$org) | .id' | head -n1)"
  if [[ -z "$account_id" ]]; then
    local create_account_json
    create_account_json="$(curl -sk -X POST "${admin_url}/admin/api/accounts.json" \
      -d "access_token=${token}" \
      --data-urlencode "org_name=${account_org}" \
      --data-urlencode "username=${account_org}" \
      --data-urlencode "email=${account_org}@example.com")"
    account_id="$(echo "$create_account_json" | jq -r '.account.id // empty')"
  fi
  if [[ -z "$account_id" ]]; then
    echo "Warning: failed to resolve/create 3scale developer account ${account_org}." >&2
    return 0
  fi

  local apps_json app_id
  apps_json="$(curl -sk "${admin_url}/admin/api/accounts/${account_id}/applications.json?access_token=${token}&per_page=500")"
  app_id="$(echo "$apps_json" | jq -r --arg cid "$client_id" '.applications[]?.application | select(.application_id==$cid) | .id' | head -n1)"
  if [[ -z "$app_id" ]]; then
    local create_app_json
    create_app_json="$(curl -sk -X POST "${admin_url}/admin/api/accounts/${account_id}/applications.json" \
      -d "access_token=${token}" \
      --data-urlencode "name=${client_id}" \
      --data-urlencode "plan_id=${plan_id}" \
      --data-urlencode "description=OIDC app for integration-hub" \
      --data-urlencode "application_id=${client_id}")"
    app_id="$(echo "$create_app_json" | jq -r '.application.id // empty')"
  fi
  if [[ -z "$app_id" ]]; then
    echo "Warning: failed to resolve/create 3scale application for clientId ${client_id}." >&2
    return 0
  fi

  echo "3scale OIDC mapping ensured: productId=${product_id}, planId=${plan_id}, accountId=${account_id}, appId=${app_id}, clientId=${client_id}"
}

ensure_3scale_mapping_rules() {
  local ns="integration-hub-ns"
  local provider_secret="$THREESCALE_PROVIDER_ACCOUNT_NAME"
  local product_name="integration-hub-product"

  local admin_url token product_id
  admin_url="$(oc -n "$ns" get secret "$provider_secret" -o jsonpath='{.data.adminURL}' 2>/dev/null | base64 -d || true)"
  token="$(oc -n "$ns" get secret "$provider_secret" -o jsonpath='{.data.token}' 2>/dev/null | base64 -d || true)"
  product_id="$(oc -n "$ns" get product "$product_name" -o jsonpath='{.status.productId}' 2>/dev/null || true)"

  if [[ -z "$admin_url" || -z "$token" || -z "$product_id" ]]; then
    echo "Warning: cannot ensure 3scale mapping rules (missing adminURL/token/productId)." >&2
    return 0
  fi

  local metrics_json hits_metric_id
  metrics_json="$(curl -sk "${admin_url}/admin/api/services/${product_id}/metrics.json?access_token=${token}")"
  hits_metric_id="$(echo "$metrics_json" | jq -r '.metrics[]?.metric | select(.system_name=="hits") | .id' | head -n1)"
  if [[ -z "$hits_metric_id" ]]; then
    echo "Warning: cannot ensure 3scale mapping rules (hits metric missing)." >&2
    return 0
  fi

  create_rule_if_missing() {
    local method="$1"
    local pattern="$2"
    local existing
    existing="$(curl -sk "${admin_url}/admin/api/services/${product_id}/proxy/mapping_rules.json?access_token=${token}" \
      | jq -r --arg m "$method" --arg p "$pattern" '.mapping_rules[]?.mapping_rule | select(.http_method==$m and .pattern==$p) | .id' | head -n1)"
    if [[ -n "$existing" ]]; then
      return 0
    fi
    curl -sk -X POST "${admin_url}/admin/api/services/${product_id}/proxy/mapping_rules.json" \
      -d "access_token=${token}" \
      -d "http_method=${method}" \
      -d "pattern=${pattern}" \
      -d "metric_id=${hits_metric_id}" \
      -d "delta=1" \
      -d "last=false" >/dev/null
  }

  create_rule_if_missing "POST" "/api/integration/dispatch/{target}"
  create_rule_if_missing "POST" "/api/integration/dispatch-sync/{target}"
  create_rule_if_missing "POST" "/api/integration/route-status"
  create_rule_if_missing "GET" "/api/integration/status/{correlationId}"
  create_rule_if_missing "GET" "/api/integration/status/{correlationId}/latest"

  # Publish updated proxy config for hosted APIcast.
  curl -sk -X POST "${admin_url}/admin/api/services/${product_id}/proxy/deploy.json" \
    -d "access_token=${token}" \
    -d "environment=sandbox" >/dev/null || true
  curl -sk -X POST "${admin_url}/admin/api/services/${product_id}/proxy/deploy.json" \
    -d "access_token=${token}" \
    -d "environment=production" >/dev/null || true

  echo "3scale mapping rules ensured for productId=${product_id}"
}

if ! oc whoami >/dev/null 2>&1; then
  echo "Not logged in to OpenShift. Please run: oc login <cluster-api-url>" >&2
  exit 1
fi

GIT_REMOTE="$(git -C "$ROOT_DIR" remote get-url origin 2>/dev/null || true)"
DEFAULT_GIT_REPO_URL="$(load_default_from_env GIT_REPO_URL)"
DEFAULT_GITOPS_REPO_URL="$(load_default_from_env GITOPS_REPO_URL)"
DEFAULT_GITOPS_LOCAL_PATH_FROM_ENV="$(load_default_from_env GITOPS_LOCAL_PATH)"
DEFAULT_QUAY_ORG="$(load_default_from_env QUAY_ORG)"
DEFAULT_3SCALE_ACCOUNT="$(load_default_from_env THREESCALE_PROVIDER_ACCOUNT_NAME)"
DEFAULT_KEYCLOAK_ISSUER="$(load_default_from_env KEYCLOAK_ISSUER_ENDPOINT)"
DEFAULT_SCANNER_TYPE="$(load_default_from_env DEFAULT_SCANNER_TYPE)"
DEFAULT_TRIVY_SEVERITY="$(load_default_from_env DEFAULT_TRIVY_SEVERITY)"
DEFAULT_MAVEN_REPO_USER="$(load_default_from_env MAVEN_REPO_USERNAME)"

DEFAULT_GIT_REPO_URL="${DEFAULT_GIT_REPO_URL:-$GIT_REMOTE}"
DEFAULT_GITOPS_REPO_URL="${DEFAULT_GITOPS_REPO_URL:-https://github.com/arencloud/integration-hub-service-gitops.git}"
DEFAULT_GITOPS_LOCAL_PATH_FROM_ENV="${DEFAULT_GITOPS_LOCAL_PATH_FROM_ENV:-$DEFAULT_GITOPS_LOCAL_PATH}"
DEFAULT_QUAY_ORG="${DEFAULT_QUAY_ORG:-arencloud}"
DEFAULT_3SCALE_ACCOUNT="${DEFAULT_3SCALE_ACCOUNT:-3scale-provider-account}"
DEFAULT_KEYCLOAK_ISSUER="${DEFAULT_KEYCLOAK_ISSUER:-https://keycloak.example.com/realms/integration}"
DEFAULT_SCANNER_TYPE="${DEFAULT_SCANNER_TYPE:-trivy}"
DEFAULT_TRIVY_SEVERITY="${DEFAULT_TRIVY_SEVERITY:-CRITICAL}"
DEFAULT_MAVEN_REPO_USER="${DEFAULT_MAVEN_REPO_USER:-egevorky}"

echo "Integration Hub E2E bootstrap wizard"
echo "Root directory: $ROOT_DIR"
$DRY_RUN && echo "Running in dry-run mode: no cluster changes will be made."
echo

prompt GIT_REPO_URL "Application source repository URL for Tekton clone" "$DEFAULT_GIT_REPO_URL"
prompt GITOPS_REPO_URL "GitOps repository URL for Argo/update-gitops" "$DEFAULT_GITOPS_REPO_URL"
prompt GITOPS_LOCAL_PATH "Local path to checked-out GitOps repo" "$DEFAULT_GITOPS_LOCAL_PATH_FROM_ENV"
prompt QUAY_ORG "Quay organization" "$DEFAULT_QUAY_ORG"
prompt THREESCALE_PROVIDER_ACCOUNT_NAME "3scale provider account name" "$DEFAULT_3SCALE_ACCOUNT"
prompt KEYCLOAK_ISSUER_ENDPOINT "Keycloak issuer endpoint for 3scale OIDC" "$DEFAULT_KEYCLOAK_ISSUER"
prompt DEFAULT_SCANNER_TYPE "Default scanner type (trivy|acs)" "$DEFAULT_SCANNER_TYPE"
if [[ "$DEFAULT_SCANNER_TYPE" != "trivy" && "$DEFAULT_SCANNER_TYPE" != "acs" ]]; then
  DEFAULT_SCANNER_TYPE="trivy"
fi
prompt DEFAULT_TRIVY_SEVERITY "Default Trivy severities" "$DEFAULT_TRIVY_SEVERITY"

if [[ "$DEFAULT_SCANNER_TYPE" != "trivy" && "$DEFAULT_SCANNER_TYPE" != "acs" ]]; then
  echo "Invalid scanner type '$DEFAULT_SCANNER_TYPE'. Must be trivy or acs." >&2
  exit 1
fi
if [[ ! -d "$GITOPS_LOCAL_PATH/.git" ]]; then
  echo "GITOPS_LOCAL_PATH must be a local git checkout: $GITOPS_LOCAL_PATH" >&2
  exit 1
fi

echo
echo "CI secrets (namespace: ci-pipelines-ns)"
prompt QUAY_USERNAME "Quay username/robot"
prompt_secret QUAY_PASSWORD "Quay password/token"
prompt QUAY_EMAIL "Quay email"
prompt INTERNAL_REGISTRY_HOST "OpenShift internal registry host" "image-registry.openshift-image-registry.svc:5000"
prompt GIT_USERNAME "Git username for pushing kustomization tag updates"
prompt_secret GIT_TOKEN "Git token/password for pushing kustomization tag updates"
prompt MAVEN_REPO_USERNAME "Private Maven repo username" "$DEFAULT_MAVEN_REPO_USER"
prompt_secret MAVEN_REPO_PASSWORD "Private Maven repo password"
if [[ "$DEFAULT_SCANNER_TYPE" == "acs" ]]; then
  prompt_secret ROX_API_TOKEN "ACS API token (rox-api-token secret)"
else
  ROX_API_TOKEN=""
fi

echo
echo "Runtime secrets"
echo "integration-hub-ns / integration-hub-runtime"
prompt KAFKA_BOOTSTRAP_SERVERS "KAFKA_BOOTSTRAP_SERVERS"
prompt KEYCLOAK_URL "KEYCLOAK_URL (realm URL)"
prompt KEYCLOAK_CLIENT_ID "KEYCLOAK_CLIENT_ID"
prompt_secret KEYCLOAK_CLIENT_SECRET "KEYCLOAK_CLIENT_SECRET"
prompt OCIPI_DB_URL "OCIPI_DB_URL (JDBC)"
prompt OCIPI_DB_USER "OCIPI_DB_USER"
prompt_secret OCIPI_DB_PASS "OCIPI_DB_PASS"
prompt STATUS_DB_URL "STATUS_DB_URL (JDBC)"
prompt STATUS_DB_USER "STATUS_DB_USER"
prompt_secret STATUS_DB_PASS "STATUS_DB_PASS"
prompt EHURT_TOKEN_URL "EHURT_TOKEN_URL" "${KEYCLOAK_URL%/}/protocol/openid-connect/token"
prompt EHURT_CLIENT_ID "EHURT_CLIENT_ID" "$KEYCLOAK_CLIENT_ID"
read -r -s -p "EHURT_CLIENT_SECRET [press Enter to reuse KEYCLOAK_CLIENT_SECRET]: " EHURT_CLIENT_SECRET || true
echo
if [[ -z "${EHURT_CLIENT_SECRET:-}" ]]; then
  EHURT_CLIENT_SECRET="$KEYCLOAK_CLIENT_SECRET"
fi
prompt EHURT_REST_URL "EHURT_REST_URL" "http://ehurt-service.ehurt-ns.svc.cluster.local:8083/api/process"

echo
echo "d7i-soap-ns / d7i-soap-runtime"
prompt D7I_BASIC_USER "D7I_BASIC_USER" "d7i-user"
prompt_secret D7I_BASIC_PASS "D7I_BASIC_PASS"

echo
echo "ocipi-viewer-ns / ocipi-viewer-runtime"
prompt OCIPI_VIEWER_DB_URL "OCIPI_DB_URL for ocipi-viewer" "$OCIPI_DB_URL"
prompt OCIPI_VIEWER_DB_USER "OCIPI_DB_USER for ocipi-viewer" "$OCIPI_DB_USER"
read -r -s -p "OCIPI_DB_PASS for ocipi-viewer [press Enter to reuse OCIPI_DB_PASS]: " OCIPI_VIEWER_DB_PASS || true
echo
if [[ -z "${OCIPI_VIEWER_DB_PASS:-}" ]]; then
  OCIPI_VIEWER_DB_PASS="$OCIPI_DB_PASS"
fi

echo
prompt_yes_no APPLY_3SCALE "Apply 3scale manifests now?" "y"
prompt_yes_no TRIGGER_PIPELINES "Trigger all example PipelineRuns now?" "y"

echo
if $DRY_RUN; then
  echo "[dry-run] Would write $ENV_FILE with collected values."
else
  echo "Writing $ENV_FILE"
  cat > "$ENV_FILE" <<EOF
# Generated by platform/scripts/bootstrap-e2e.sh
GIT_REPO_URL=$GIT_REPO_URL
GITOPS_REPO_URL=$GITOPS_REPO_URL
GITOPS_LOCAL_PATH=$GITOPS_LOCAL_PATH
QUAY_ORG=$QUAY_ORG
THREESCALE_PROVIDER_ACCOUNT_NAME=$THREESCALE_PROVIDER_ACCOUNT_NAME
KEYCLOAK_ISSUER_ENDPOINT=$KEYCLOAK_ISSUER_ENDPOINT
DEFAULT_SCANNER_TYPE=$DEFAULT_SCANNER_TYPE
DEFAULT_TRIVY_SEVERITY=$DEFAULT_TRIVY_SEVERITY
MAVEN_REPO_USERNAME=$MAVEN_REPO_USERNAME
EOF
fi

echo "Rendering manifests from prod.env"
run_cmd "\"$ROOT_DIR/platform/scripts/render-prod.sh\" \"$ENV_FILE\""

echo "Applying namespaces"
run_cmd "oc apply -k \"$GITOPS_LOCAL_PATH/platform/namespaces\""

if ! $DRY_RUN; then
  echo "Checking Tekton APIs/CRDs"
  check_tekton_apis
  wait_for_tekton_api_discovery
else
  echo "[dry-run] Skipping live Tekton CRD/API check"
fi

echo "Deploying Tekton stack"
run_cmd "oc -n ci-pipelines-ns apply -k \"$ROOT_DIR/platform/tekton/base\""

echo "Creating CI secrets"
if $DRY_RUN; then
  echo "[dry-run] Create merged registry secret: registry-auth-secret (quay robot + service account internal registry + registry.redhat.io from cluster pull-secret)"
else
  QUAY_CFG="$(jq -n \
    --arg user "${QUAY_USERNAME}" \
    --arg pass "${QUAY_PASSWORD}" \
    --arg email "${QUAY_EMAIL}" \
    --arg auth "$(printf '%s' "${QUAY_USERNAME}:${QUAY_PASSWORD}" | base64 | tr -d '\n')" \
    '{auths: {"quay.io": {username: $user, password: $pass, email: $email, auth: $auth}}}')"
  INTERNAL_TOKEN="$(oc -n ci-pipelines-ns create token app-ci-bot)"
  INTERNAL_AUTH="$(printf '%s' "serviceaccount:${INTERNAL_TOKEN}" | base64 | tr -d '\n')"
  INTERNAL_CFG="$(jq -n --arg ia "${INTERNAL_AUTH}" '{
    auths: {
      "image-registry.openshift-image-registry.svc:5000": {auth: $ia},
      "image-registry.openshift-image-registry.svc.cluster.local:5000": {auth: $ia}
    }
  }')"
  PULL_SECRET_CFG="$(oc -n openshift-config get secret pull-secret -o jsonpath='{.data.\.dockerconfigjson}' | base64 -d)"
  REDHAT_CFG="$(printf '%s' "$PULL_SECRET_CFG" | jq 'if (.auths["registry.redhat.io"]? != null) then {auths: {"registry.redhat.io": .auths["registry.redhat.io"]}} else {auths: {}} end')"
  MERGED_CFG="$(jq -n --argjson q "$QUAY_CFG" --argjson i "$INTERNAL_CFG" --argjson r "$REDHAT_CFG" '{auths: (($q.auths // {}) + ($i.auths // {}) + ($r.auths // {}))}')"

  TMP_DOCKERCONFIG="$(mktemp)"
  printf '%s\n' "$MERGED_CFG" > "$TMP_DOCKERCONFIG"

  oc -n ci-pipelines-ns create secret generic registry-auth-secret \
    --type=kubernetes.io/dockerconfigjson \
    --from-file=.dockerconfigjson="$TMP_DOCKERCONFIG" \
    --dry-run=client -o yaml | oc apply -f -
  rm -f "$TMP_DOCKERCONFIG"
fi
run_cmd "oc -n ci-pipelines-ns create secret generic gitops-push-secret --from-literal=username=\"${GIT_USERNAME}\" --from-literal=password=\"${GIT_TOKEN}\" --dry-run=client -o yaml | oc apply -f -"
run_cmd "oc -n ci-pipelines-ns create secret generic maven-repo-credentials --from-literal=username=\"${MAVEN_REPO_USERNAME}\" --from-literal=password=\"${MAVEN_REPO_PASSWORD}\" --dry-run=client -o yaml | oc apply -f -"
if [[ "$DEFAULT_SCANNER_TYPE" == "acs" ]]; then
  run_cmd "oc -n ci-pipelines-ns create secret generic rox-api-token --from-literal=token=\"${ROX_API_TOKEN}\" --dry-run=client -o yaml | oc apply -f -"
fi
run_cmd "oc -n ci-pipelines-ns secrets link app-ci-bot registry-auth-secret --for=pull,mount"
run_cmd "oc -n ci-pipelines-ns secrets link app-ci-bot maven-repo-credentials --for=mount"

echo "Granting SCC and image pull access for rootless build tasks"
run_cmd "oc adm policy add-scc-to-user pipelines-scc -z app-ci-bot -n ci-pipelines-ns"
run_cmd "oc -n openshift policy add-role-to-user system:image-puller system:serviceaccount:ci-pipelines-ns:app-ci-bot"

echo "Configuring image push policies for app-ci-bot service account"
run_cmd "oc -n integration-hub-ns policy add-role-to-user system:image-pusher system:serviceaccount:ci-pipelines-ns:app-ci-bot"
run_cmd "oc -n d7i-soap-ns policy add-role-to-user system:image-pusher system:serviceaccount:ci-pipelines-ns:app-ci-bot"
run_cmd "oc -n ehurt-ns policy add-role-to-user system:image-pusher system:serviceaccount:ci-pipelines-ns:app-ci-bot"
run_cmd "oc -n ocipi-viewer-ns policy add-role-to-user system:image-pusher system:serviceaccount:ci-pipelines-ns:app-ci-bot"

echo "Creating runtime secrets"
run_cmd "oc -n integration-hub-ns create secret generic integration-hub-runtime \
  --from-literal=KAFKA_BOOTSTRAP_SERVERS=\"${KAFKA_BOOTSTRAP_SERVERS}\" \
  --from-literal=KEYCLOAK_URL=\"${KEYCLOAK_URL}\" \
  --from-literal=KEYCLOAK_CLIENT_ID=\"${KEYCLOAK_CLIENT_ID}\" \
  --from-literal=KEYCLOAK_CLIENT_SECRET=\"${KEYCLOAK_CLIENT_SECRET}\" \
  --from-literal=OCIPI_DB_URL=\"${OCIPI_DB_URL}\" \
  --from-literal=OCIPI_DB_USER=\"${OCIPI_DB_USER}\" \
  --from-literal=OCIPI_DB_PASS=\"${OCIPI_DB_PASS}\" \
  --from-literal=STATUS_DB_URL=\"${STATUS_DB_URL}\" \
  --from-literal=STATUS_DB_USER=\"${STATUS_DB_USER}\" \
  --from-literal=STATUS_DB_PASS=\"${STATUS_DB_PASS}\" \
  --from-literal=EHURT_TOKEN_URL=\"${EHURT_TOKEN_URL}\" \
  --from-literal=EHURT_CLIENT_ID=\"${EHURT_CLIENT_ID}\" \
  --from-literal=EHURT_CLIENT_SECRET=\"${EHURT_CLIENT_SECRET}\" \
  --from-literal=EHURT_REST_URL=\"${EHURT_REST_URL}\" \
  --dry-run=client -o yaml | oc apply -f -"

run_cmd "oc -n d7i-soap-ns create secret generic d7i-soap-runtime \
  --from-literal=D7I_BASIC_USER=\"${D7I_BASIC_USER}\" \
  --from-literal=D7I_BASIC_PASS=\"${D7I_BASIC_PASS}\" \
  --dry-run=client -o yaml | oc apply -f -"

run_cmd "oc -n ocipi-viewer-ns create secret generic ocipi-viewer-runtime \
  --from-literal=OCIPI_DB_URL=\"${OCIPI_VIEWER_DB_URL}\" \
  --from-literal=OCIPI_DB_USER=\"${OCIPI_VIEWER_DB_USER}\" \
  --from-literal=OCIPI_DB_PASS=\"${OCIPI_VIEWER_DB_PASS}\" \
  --dry-run=client -o yaml | oc apply -f -"

echo "Bootstrapping Argo CD root app"
run_cmd "oc -n openshift-gitops apply -f \"$GITOPS_LOCAL_PATH/platform/gitops/root-application.yaml\""

if [[ "$APPLY_3SCALE" == "yes" ]]; then
  echo "Applying 3scale resources"
  if ! $DRY_RUN; then
    echo "Checking 3scale APIs/CRDs"
    check_3scale_apis
    echo "Validating 3scale manifests with server-side dry-run"
    validate_3scale_bundle
  else
    echo "[dry-run] Skipping live 3scale CRD/API checks"
  fi
  run_cmd "oc -n integration-hub-ns apply -k \"$GITOPS_LOCAL_PATH/platform/3scale/base\""
  if ! $DRY_RUN; then
    echo "Ensuring 3scale OIDC mapping (application plan + app for Keycloak client)"
    ensure_3scale_oidc_mapping
    if ! oc get crd mappingrules.capabilities.3scale.net >/dev/null 2>&1; then
      echo "MappingRule CRD missing; ensuring required mapping rules via 3scale Admin API"
      ensure_3scale_mapping_rules
    fi
  fi
fi

if [[ "$TRIGGER_PIPELINES" == "yes" ]]; then
  echo "Starting PipelineRuns"
  run_cmd "oc create -f \"$ROOT_DIR/platform/tekton/examples/pipelinerun-integration-hub.yaml\""
  run_cmd "oc create -f \"$ROOT_DIR/platform/tekton/examples/pipelinerun-d7i.yaml\""
  run_cmd "oc create -f \"$ROOT_DIR/platform/tekton/examples/pipelinerun-ehurt.yaml\""
  run_cmd "oc create -f \"$ROOT_DIR/platform/tekton/examples/pipelinerun-ocipi-viewer.yaml\""
fi

echo
echo "Bootstrap complete."
echo "Watch pipelines: oc -n ci-pipelines-ns get pipelineruns"
echo "Watch Argo apps: oc -n openshift-gitops get applications"
echo "Check pods per namespace:"
echo "  oc -n integration-hub-ns get pods"
echo "  oc -n d7i-soap-ns get pods"
echo "  oc -n ehurt-ns get pods"
echo "  oc -n ocipi-viewer-ns get pods"
