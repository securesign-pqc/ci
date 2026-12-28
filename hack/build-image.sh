#!/usr/bin/env bash
# build-image.sh REPO_DIR TAG
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1091
source "${root}/hack/lib.sh"

repo="$(cd "$1" && pwd)"
tag="$2"
registry="${REGISTRY_HOST:-localhost:5001}"

# shellcheck disable=SC1091
source "${repo}/.sealhouse/build.env"

"${root}/hack/verify-base-images.sh" >&2

# A rebuild passes the version its image recorded: describe moves as the sync brings in tags.
version="${BUILD_VERSION:-$(git -C "${repo}" describe --tags --always --dirty)}"
commit="$(git -C "${repo}" rev-parse HEAD)"
epoch="$(git -C "${repo}" log -1 --format=%ct HEAD)"
ldflags=""
if [ -n "${LDFLAGS_PKG:-}" ]; then
  ldflags="-X ${LDFLAGS_PKG}.gitVersion=${version} -X ${LDFLAGS_PKG}.gitCommit=${commit} -X ${LDFLAGS_PKG}.gitTreeState=clean"
fi
# A binary that keeps its version in one string variable, such as dex's main.version.
if [ -n "${VERSION_VAR:-}" ]; then
  ldflags="${ldflags:+${ldflags} }-X ${VERSION_VAR}=${version}"
fi

ref="${registry}/${gh_org}/${IMAGE}:${tag}"
cache=()
if [ "${BUILD_NO_CACHE:-}" = 1 ]; then cache=(--no-cache); fi
docker build "${cache[@]}" -f "${repo}/${CONTAINERFILE}" \
  --build-arg BUILDER="$(lock HI_GO_BUILDER)" \
  --build-arg RUNTIME="$(lock HI_CORE_RUNTIME)" \
  --build-arg LDFLAGS="${ldflags}" \
  --build-arg SOURCE_DATE_EPOCH="${epoch}" \
  --provenance=false \
  --label org.opencontainers.image.revision="${commit}" \
  --label org.opencontainers.image.version="${version}" \
  --output "type=image,name=${ref},rewrite-timestamp=true,unpack=false,oci-mediatypes=true" "${repo}" >&2

"${root}/hack/test-image.sh" "${repo}" "${ref}" >&2

start_registry
# The digest comes from the push: the registry can lag in serving the new tag.
push="$(docker push "${ref}" | tee /dev/stderr)"
digest="$(sed -n 's/.*: digest: \(sha256:[0-9a-f]\{64\}\) size: .*/\1/p' <<<"${push}" | tail -1)"
[ -n "${digest}" ] || { echo "docker push printed no digest for ${ref}" >&2; exit 1; }
"${root}/hack/sign-image.sh" "${registry}/${gh_org}/${IMAGE}@${digest}"
echo "${IMAGE}@${digest}"
