#!/usr/bin/env bash
# Verifies the Red Hat signature on every Hummingbird image pinned in images.lock, then pulls each by
# digest so a build reads them locally.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
key="${root}/keys/redhat-release3.pub"
command -v cosign >/dev/null || {
  echo "cosign is not installed (go install github.com/sigstore/cosign/v3/cmd/cosign@v3.1.4)" >&2
  exit 1
}

# retry runs a command up to four times, waiting longer each time: Red Hat's registry now and then
# refuses an anonymous request that it accepts again a little later. The last failure's output is shown.
retry() {
  local i out
  for ((i = 1; ; i++)); do
    if out="$("$@" 2>&1 </dev/null)"; then return 0; fi
    if [ "${i}" -ge 4 ]; then
      printf '%s\n' "${out}" >&2
      return 1
    fi
    echo "attempt ${i} failed; retrying in $((i * 15))s" >&2
    sleep $((i * 15))
  done
}

grep -E '^HI_[A-Z_]+=' "${root}/images.lock" | while IFS='=' read -r name ref; do
  # cosign verifies by digest; drop the tag so the reference is repo@digest.
  repo="${ref%%@*}"
  repo="${repo%:*}"
  digest="${ref##*@}"
  echo "verifying ${name} ${repo}@${digest}"
  retry cosign verify --key "${key}" --insecure-ignore-tlog=true "${repo}@${digest}" || {
    echo "signature verification failed for ${name}" >&2
    exit 1
  }
  retry docker pull -q "${repo}@${digest}" || {
    echo "cannot pull ${name}" >&2
    exit 1
  }
done
echo "all Hummingbird base images verified and pulled"
