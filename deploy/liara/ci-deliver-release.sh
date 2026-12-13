#!/usr/bin/env bash
# Gets one release onto the Liara VM and applies it. Run by .github/workflows/deploy-liara.yml.
#
#   ci-deliver-release.sh pull  <sha>   the VM downloads release.tar from GitHub's artifact storage
#   ci-deliver-release.sh push  <sha>   fallback: scp release.tar + release.sha256 from the cwd
#   ci-deliver-release.sh apply <sha>   bj-liara-apply on the VM, then the health check
#
# Why pull: transfers INTO the VM from abroad can drop to ~10 KB/s, while downloads the VM starts
# are fast but throttled per connection (2026-12-11, docs/AGENT-LOG.md). So the VM downloads with
# curl, gives up on any connection slower than 100 KB/s for 20 s, and resumes on a new one with a
# fresh signed URL. `pull` exits 3 when the release did not arrive in PULL_SECONDS; the workflow
# then runs `push`.
#
# The signed URL and the token never appear in argv or output: both curl calls read their URL and
# headers from a config on stdin (-K -), and the URL reaches the VM on ssh's stdin.
# The checksum comes from the build (RELEASE_SHA256), never from the download.
set -euo pipefail
umask 077
MODE=${1:-}
VERSION=${2:-}
[[ "$VERSION" =~ ^[0-9a-f]{40}$ ]] || { echo 'Expected full commit SHA' >&2; exit 1; }
HOST=${LIARA_HOST:-62.60.191.132}
PORT=${LIARA_PORT:-32222}
USER_AT="${LIARA_USER:-bj-deploy}@$HOST"
INCOMING=${LIARA_INCOMING:-/var/lib/bj-deploy/incoming}
KEY=${LIARA_SSH_KEY_FILE:-$HOME/.ssh/liara}
SSH_OPTS=(-i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=15 -o ServerAliveInterval=30)
TAR="$INCOMING/$VERSION.tar"
URL_OK='^https://[]!#-[^-~]+$'
SUM="$INCOMING/$VERSION.sha256"

vm() { ssh -T -p "$PORT" "${SSH_OPTS[@]}" "$USER_AT" "$1"; }

pull() {
  : "${GITHUB_TOKEN:?}" "${GITHUB_REPOSITORY:?}" "${RELEASE_ARTIFACT_ID:?}" "${RELEASE_SHA256:?}" "${RELEASE_SIZE:?}"
  [[ "$RELEASE_SHA256" =~ ^[0-9a-f]{64}$ ]] && [[ "$RELEASE_SIZE" =~ ^[0-9]+$ ]] && [[ "$RELEASE_ARTIFACT_ID" =~ ^[0-9]+$ ]] \
    || { echo 'pull: bad build outputs' >&2; return 1; }
  local api=${GITHUB_API_URL:-https://api.github.com} limit=${PULL_SECONDS:-600} pause=${PULL_RETRY_SLEEP:-3}
  local start=$SECONDS attempt=0 have url left answer code rc

  # Leftovers of other releases (a cancelled run leaves a partial tar), then the checksum from CI.
  vm "find '$INCOMING' -maxdepth 1 -type f \\( -name '*.tar' -o -name '*.sha256' \\) -mtime +0 ! -name '$VERSION.*' -delete"
  printf '%s  release.tar\n' "$RELEASE_SHA256" | vm "cat > '$SUM'"

  while :; do
    have=$(vm "if [ -f '$TAR' ]; then wc -c < '$TAR'; else echo 0; fi" | tr -d ' ')
    [[ "$have" =~ ^[0-9]+$ ]] || have=0
    if [ "$have" -gt "$RELEASE_SIZE" ]; then vm "rm -f '$TAR'"; have=0; fi
    if [ "$have" -eq "$RELEASE_SIZE" ]; then
      if [ "$(vm "sha256sum '$TAR' | cut -d' ' -f1")" = "$RELEASE_SHA256" ]; then
        echo "pull: delivered $RELEASE_SIZE bytes in $((SECONDS - start)) s ($attempt attempts)"
        return 0
      fi
      vm "rm -f '$TAR'"
      echo 'pull: checksum mismatch, file removed' >&2
      return 3
    fi
    left=$((limit - (SECONDS - start)))
    if [ "$left" -le 0 ]; then
      echo "pull: not delivered in $limit s ($have of $RELEASE_SIZE bytes after $attempt attempts)" >&2
      return 3
    fi
    attempt=$((attempt + 1))
    # A fresh signed URL each attempt (they last ~10 min). -w prints the redirect, never followed here.
    answer=$(printf 'url = "%s/repos/%s/actions/artifacts/%s/zip"\nheader = "Authorization: Bearer %s"\nheader = "Accept: application/vnd.github+json"\n' \
      "$api" "$GITHUB_REPOSITORY" "$RELEASE_ARTIFACT_ID" "$GITHUB_TOKEN" \
      | curl -sS --max-time 30 -o /dev/null -w '%{http_code} %{redirect_url}' -K - 2>/dev/null) || answer="000"
    code=${answer%% *}; url=${answer#* }
    case "$code" in
      30[1278]) ;;
      4??) echo "pull: GitHub refused the artifact ($code), giving up" >&2; return 3 ;;
      *) echo "pull: attempt $attempt: GitHub answered $code, retrying" >&2; sleep "$pause"; continue ;;
    esac
    # The URL goes into a curl config: refuse anything that could break out of the quotes or
    # the line (quotes, backslashes, spaces, control characters).
    if ! [[ "$url" =~ $URL_OK ]]; then
      echo "pull: attempt $attempt: unusable download URL" >&2
      sleep "$pause"; continue
    fi
    set +e
    printf 'url = "%s"\noutput = "%s"\n' "$url" "$TAR" \
      | vm "curl -sS --fail -C - --speed-limit 100000 --speed-time 20 --max-time $(( left < 300 ? left : 300 )) -K -"
    rc=$?
    set -e
    case "$rc" in
      0)
        # A clean finish must leave exactly the expected bytes; anything else (e.g. a zip
        # instead of the raw tar) will not fix itself, so fall back now.
        have=$(vm "if [ -f '$TAR' ]; then wc -c < '$TAR'; else echo 0; fi" | tr -d ' ')
        if [ "$have" != "$RELEASE_SIZE" ]; then
          vm "rm -f '$TAR'"
          echo "pull: download ended at $have of $RELEASE_SIZE bytes, file removed" >&2
          return 3
        fi
        echo "pull: attempt $attempt finished" ;;
      33) vm "rm -f '$TAR'"; echo "pull: attempt $attempt: storage refused to resume, starting over" >&2 ;;
      *) echo "pull: attempt $attempt stopped (curl $rc: slow or dropped), resuming" >&2; sleep "$pause" ;;
    esac
  done
}

push() {
  sha256sum --check release.sha256
  # A pull cut off by the step timeout may leave the VM's curl appending to this path for a
  # moment; a new file (new inode) keeps its bytes out of the pushed one.
  vm "rm -f '$TAR' '$SUM'"
  scp -P "$PORT" "${SSH_OPTS[@]}" release.tar "$USER_AT:$TAR"
  scp -P "$PORT" "${SSH_OPTS[@]}" release.sha256 "$USER_AT:$SUM"
  echo 'push: delivered by scp'
}

apply() {
  vm "sudo -n /usr/local/sbin/bj-liara-apply $VERSION"
  curl --fail --retry 3 --max-time 20 https://bjeng.app/api/health

  # Best effort after the required public check. Keep the signed-out Home redirect.
  local path headers
  for path in login home; do
    vm "curl -fs -o /dev/null --max-time 30 --resolve bjeng.app:443:127.0.0.1 https://bjeng.app/$path" ||
      echo "::warning::Liara warm-up failed for /$path"
  done
  if ! headers=$(vm "curl -fsI --max-time 30 --resolve bjeng.app:443:127.0.0.1 https://bjeng.app/login"); then
    echo '::warning::Could not check Liara gateway headers'
  elif grep -Eiq '^connection:[[:space:]]*close[[:space:]]*$' <<< "$headers"; then
    echo '::warning::Liara gateway still sends Connection: close — the running Caddy has an old Caddyfile; restart the gateway (docs/DEPLOY-LIARA.md)'
  fi
}

case "$MODE" in
  pull) pull ;;
  push) push ;;
  apply) apply ;;
  *) echo 'usage: ci-deliver-release.sh pull|push|apply <sha>' >&2; exit 1 ;;
esac
