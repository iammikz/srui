#!/usr/bin/env bash
# Rebuild the srui docs site Docker deployment.
#
# Usage:
#   ./rebuild-docs.sh          # pull latest, rebuild image, swap container, verify
#   ./rebuild-docs.sh --no-pull # skip git pull (rebuild current checkout only)
#
# Requires: git, docker (via sg wrapper for the mikzdev user), curl.

set -euo pipefail

cd "$(dirname "$0")"

IMAGE="srui-docs"
CONTAINER="srui-docs"
PORT="5801"
DOMAIN="https://srui.mikztravina.com"

# sg docker wrapper for group-based access; falls back to plain docker
if command -v sg >/dev/null 2>&1 && sg docker -c "docker info" >/dev/null 2>&1; then
  DOCKER=(sg docker -c)
else
  DOCKER=(docker)
fi

run_docker() { "${DOCKER[@]}" "$@"; }

PULL=1
if [[ "${1:-}" == "--no-pull" ]]; then
  PULL=0
fi

echo "== srui docs rebuild =="

# 1. Pull latest (unless skipped)
if [[ "$PULL" -eq 1 ]]; then
  echo "-- git pull --ff-only"
  BEFORE=$(git rev-parse --short HEAD)
  git pull --ff-only
  AFTER=$(git rev-parse --short HEAD)
  if [[ "$BEFORE" == "$AFTER" ]]; then
    echo "   already at $AFTER (no new commits)"
  else
    echo "   $BEFORE -> $AFTER"
  fi
fi

# 2. Rebuild the image
echo "-- docker build -t ${IMAGE} ."
if ! run_docker "docker build -t ${IMAGE} ." > /tmp/srui-docs-build.log 2>&1; then
  echo "BUILD FAILED — last lines:" >&2
  tail -20 /tmp/srui-docs-build.log >&2
  exit 1
fi
echo "   build ok"

# 3. Swap the container (name/port/restart policy preserved)
echo "-- swap container ${CONTAINER} (port ${PORT})"
run_docker "docker rm -f ${CONTAINER}" >/dev/null 2>&1 || true
run_docker "docker run -d --name ${CONTAINER} --restart unless-stopped -p ${PORT}:80 ${IMAGE}" >/dev/null

# 4. Wait for nginx to answer, then verify
echo "-- verify"
CODE=""
for _ in $(seq 1 15); do
  CODE=$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:${PORT}/" || true)
  [[ "$CODE" == "200" ]] && break
  sleep 1
done

TITLE=$(curl -s "http://localhost:${PORT}/" | grep -oE '<title>[^<]*</title>' | head -1 || true)
DOMAIN_CODE=$(curl -s -o /dev/null -w '%{http_code}' "$DOMAIN/" || true)

echo "   localhost:${PORT}  -> ${CODE}  ${TITLE}"
echo "   ${DOMAIN} -> ${DOMAIN_CODE}"

if [[ "$CODE" == "200" && "$DOMAIN_CODE" == "200" ]]; then
  echo "== done =="
else
  echo "== WARNING: unexpected status (local=${CODE} domain=${DOMAIN_CODE}) — check the container: ==" >&2
  run_docker "docker ps --filter name=${CONTAINER}" >&2 || true
  exit 1
fi
