#!/usr/bin/env bash
set -euo pipefail

: "${JFROG_ARTIFACTORY_URL:?Set JFROG_ARTIFACTORY_URL}"
: "${JFROG_REPOSITORY:?Set JFROG_REPOSITORY}"
: "${ARTIFACT_VERSION:?Set ARTIFACT_VERSION}"
: "${REGISTRY_ID:?Set REGISTRY_ID}"
: "${TARGET_IMAGE:?Set TARGET_IMAGE}"
: "${JFROG_ACCESS_TOKEN:?Set a short-lived, read-only JFROG_ACCESS_TOKEN before running Terraform}"

if [[ ! "${JFROG_ARTIFACTORY_URL}" =~ ^https://.+/artifactory$ ]]; then
  printf 'JFrog URL must use HTTPS and end in /artifactory\n' >&2
  exit 1
fi
if [[ ! "${JFROG_REPOSITORY}" =~ ^[A-Za-z0-9._-]+$ ]]; then
  printf 'invalid JFrog repository name\n' >&2
  exit 1
fi
if [[ ! "${ARTIFACT_VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([+-][0-9A-Za-z.-]+)?$ ]]; then
  printf 'artifact version must be semantic versioning without a v prefix\n' >&2
  exit 1
fi
if [[ ! "${TARGET_IMAGE}" =~ ^[a-z0-9]+\.azurecr\.io/[a-z][a-z0-9-]+:[0-9A-Za-z.+-]+$ ]]; then
  printf 'target image must be an Azure Container Registry image with an immutable version tag\n' >&2
  exit 1
fi
if [[ ! "${REGISTRY_ID}" =~ ^/subscriptions/([0-9a-fA-F-]{36})/resourceGroups/[^/]+/providers/Microsoft\.ContainerRegistry/registries/([A-Za-z0-9]+)$ ]]; then
  printf 'REGISTRY_ID must be an Azure Container Registry resource ID\n' >&2
  exit 1
fi
SUBSCRIPTION_ID="${BASH_REMATCH[1]}"
REGISTRY_NAME="${BASH_REMATCH[2]}"

for command_name in az cosign crane curl jq shasum tar; do
  command -v "${command_name}" >/dev/null 2>&1 || {
    printf '%s is required\n' "${command_name}" >&2
    exit 1
  }
done

ARTIFACT_URL="${JFROG_ARTIFACTORY_URL}/${JFROG_REPOSITORY}/azure/${ARTIFACT_VERSION}/azure-connector.oci.tar"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TEMP_DIR}"' EXIT
CURL_CONFIG="${TEMP_DIR}/curl.conf"
LAYOUT_DIR="${TEMP_DIR}/layout"
export DOCKER_CONFIG="${TEMP_DIR}/docker"

umask 077
mkdir -p "${DOCKER_CONFIG}"
cat > "${CURL_CONFIG}" <<EOF
header = "Authorization: Bearer ${JFROG_ACCESS_TOKEN}"
fail
silent
show-error
location
retry = 3
retry-all-errors
connect-timeout = 10
EOF

curl --config "${CURL_CONFIG}" --max-time 600 --output "${TEMP_DIR}/image.oci.tar" "${ARTIFACT_URL}"
curl --config "${CURL_CONFIG}" --max-time 30 --output "${TEMP_DIR}/image.oci.tar.sha256" "${ARTIFACT_URL}.sha256"
curl --config "${CURL_CONFIG}" --max-time 30 --output "${TEMP_DIR}/image.oci.tar.sigstore.json" "${ARTIFACT_URL}.sigstore.json"

EXPECTED_SHA256="$(awk 'NR == 1 { print $1 }' "${TEMP_DIR}/image.oci.tar.sha256")"
if [[ ! "${EXPECTED_SHA256}" =~ ^[0-9a-f]{64}$ ]]; then
  printf 'JFrog checksum file is invalid\n' >&2
  exit 1
fi
ACTUAL_SHA256="$(shasum -a 256 "${TEMP_DIR}/image.oci.tar" | awk '{ print $1 }')"
if [[ "${ACTUAL_SHA256}" != "${EXPECTED_SHA256}" ]]; then
  printf 'JFrog artifact checksum verification failed\n' >&2
  exit 1
fi

cosign verify-blob \
  --bundle "${TEMP_DIR}/image.oci.tar.sigstore.json" \
  --certificate-identity "https://github.com/manifest-it/mit-cloud-cost/.github/workflows/external-azure-release.yml@refs/heads/main" \
  --certificate-oidc-issuer "https://token.actions.githubusercontent.com" \
  "${TEMP_DIR}/image.oci.tar" >/dev/null

mkdir -p "${LAYOUT_DIR}"
tar -xf "${TEMP_DIR}/image.oci.tar" -C "${LAYOUT_DIR}"
if [[ ! -f "${LAYOUT_DIR}/oci-layout" || ! -f "${LAYOUT_DIR}/index.json" ]]; then
  printf 'release artifact is not a valid OCI image layout\n' >&2
  exit 1
fi
jq -e '.schemaVersion == 2 and (.manifests | length == 1)' "${LAYOUT_DIR}/index.json" >/dev/null
SOURCE_DIGEST="$(jq -r '.manifests[0].digest' "${LAYOUT_DIR}/index.json")"

REGISTRY_HOST="${TARGET_IMAGE%%/*}"
REPOSITORY_TAG="${TARGET_IMAGE#*/}"
# ACR accepts an Entra ID access token with this fixed placeholder user name.
az acr login \
  --name "${REGISTRY_NAME}" \
  --subscription "${SUBSCRIPTION_ID}" \
  --expose-token \
  --output tsv \
  --query accessToken | crane auth login "${REGISTRY_HOST}" \
  --username 00000000-0000-0000-0000-000000000000 \
  --password-stdin >/dev/null

# Version tags are immutable: re-importing the same image is a no-op, a
# different image under an existing tag is refused.
if EXISTING_DIGEST="$(crane digest "${TARGET_IMAGE}" 2>/dev/null)"; then
  if [[ "${EXISTING_DIGEST}" != "${SOURCE_DIGEST}" ]]; then
    printf 'Refusing to overwrite %s: it holds %s, release is %s\n' "${TARGET_IMAGE}" "${EXISTING_DIGEST}" "${SOURCE_DIGEST}" >&2
    exit 1
  fi
  printf 'Azure connector %s is already imported into %s\n' "${ARTIFACT_VERSION}" "${TARGET_IMAGE}"
  exit 0
fi

crane push "${LAYOUT_DIR}" "${TARGET_IMAGE}"

az acr repository update \
  --name "${REGISTRY_NAME}" \
  --subscription "${SUBSCRIPTION_ID}" \
  --image "${REPOSITORY_TAG}" \
  --write-enabled false \
  --delete-enabled false \
  --output none

printf 'Imported verified Azure connector %s into %s\n' "${ARTIFACT_VERSION}" "${TARGET_IMAGE}"
