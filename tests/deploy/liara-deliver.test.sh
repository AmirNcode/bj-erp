#!/usr/bin/env bash
# ci-deliver-release.sh with fake `ssh`, `scp` and `curl`: the "VM" is a local dir, ssh runs the
# remote command here, curl answers the GitHub API with a fake signed URL and "downloads" from a
# local file, slowly or not, as the case asks.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/vm"
SECRET='sig=TOPSECRET123'
V=0123456789abcdef0123456789abcdef01234567
head -c 300000 /dev/urandom > "$W/release.tar"
SHA=$(sha256sum "$W/release.tar" | cut -d' ' -f1)
SIZE=$(wc -c < "$W/release.tar" | tr -d ' ')

cat > "$W/bin/ssh" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "ssh $*" >> "$W/argv.log"
while [ $# -gt 0 ] && [[ "$1" != *@* ]]; do shift; done
shift
[ -f "$W/ssh.fail" ] && exit 255
if [[ "$*" == "sudo -n /usr/local/sbin/bj-liara-apply "* ]]; then echo apply >> "$W/order.log"; exit 0; fi
exec bash -c "$*"
FAKE
cat > "$W/bin/scp" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "scp $*" >> "$W/argv.log"
src=${@: -2:1}; dst=${@: -1}
cp "$src" "$W/vm/${dst##*/}"
FAKE
cat > "$W/bin/curl" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "curl $*" >> "$W/argv.log"
case "$*" in
  *bjeng.app/api/health) echo health >> "$W/order.log"; exit 0 ;;
  *"--resolve bjeng.app:443:127.0.0.1 https://bjeng.app/"*)
    if [[ "$*" == *-fsI* ]]; then
      echo headers >> "$W/order.log"
      printf 'Connection: %s\r\n' "${CONNECTION:-keep-alive}"
    else
      echo "${!#}" | sed 's|.*/||' >> "$W/order.log"
      [ -f "$W/warm.fail" ] && exit 28
    fi
    exit 0 ;;
esac
cfg=""
prev=""; for a in "$@"; do [ "$prev" = "-K" ] && [ "$a" = "-" ] && cfg=$(cat); prev=$a; done
printf '%s\n' "$cfg" >> "$W/curlcfg.log"
case "$cfg" in
  *api.github.test*)
    n=$(cat "$W/api.count" 2>/dev/null || echo 0); echo $((n+1)) > "$W/api.count"
    [ -f "$W/api.refuse" ] && { printf '403 '; exit 0; }
    [ -f "$W/api.badurl" ] && { printf '302 https://blob.test/r.tar?a="\nheader = "X: y'; exit 0; }
    printf '302 https://blob.test/release.tar?try=%s&%s' "$((n+1))" "$SECRET_FOR_FAKE"; exit 0 ;;
  *blob.test*)
    out=$(printf '%s\n' "$cfg" | sed -n 's/^output = "\(.*\)"$/\1/p')
    have=0; [ -f "$out" ] && have=$(wc -c < "$out" | tr -d ' ')
    if [[ " $* " != *" -C - "* ]] && [ "$have" -gt 0 ]; then echo "no resume flag" >&2; exit 9; fi
    k=$(cat "$W/dl.count" 2>/dev/null || echo 0); echo $((k+1)) > "$W/dl.count"
    mode=$(sed -n "$((k+1))p" "$W/dl.plan"); mode=${mode:-$(tail -n 1 "$W/dl.plan")}
    case "$mode" in
      full) tail -c +"$((have+1))" "$W/release.tar" >> "$out"; exit 0 ;;
      half) tail -c +"$((have+1))" "$W/release.tar" | head -c 100000 >> "$out"; exit 28 ;;
      none) exit 28 ;;
      short) tail -c +"$((have+1))" "$W/release.tar" | head -c 1000 >> "$out"; exit 0 ;;
      bad)  head -c "$SIZE_FOR_FAKE" /dev/zero > "$out"; exit 0 ;;
    esac ;;
  *) echo "unexpected curl $* / $cfg" >&2; exit 9 ;;
esac
FAKE
chmod +x "$W/bin/"*
export W PATH="$W/bin:$PATH" SECRET_FOR_FAKE="$SECRET" SIZE_FOR_FAKE="$SIZE"
export LIARA_INCOMING="$W/vm" LIARA_SSH_KEY_FILE="$W/key" GITHUB_TOKEN=tok-xyz \
  GITHUB_REPOSITORY=o/r GITHUB_API_URL=https://api.github.test RELEASE_ARTIFACT_ID=42 \
  RELEASE_SHA256="$SHA" RELEASE_SIZE="$SIZE" PULL_SECONDS=30 PULL_RETRY_SLEEP=0
S="$ROOT/deploy/liara/ci-deliver-release.sh"

reset() { rm -rf "$W/vm"; mkdir -p "$W/vm"; rm -f "$W"/*.log "$W"/*.count "$W/ssh.fail" "$W/api.refuse" "$W/api.badurl"; printf '%s\n' "$@" > "$W/dl.plan"; }
fail() { echo "FAIL: $*"; exit 1; }
delivered() { cmp -s "$W/vm/$V.tar" "$W/release.tar" && grep -q "^$SHA " "$W/vm/$V.sha256"; }

# (a) first try works: no scp, checksum written by CI, not downloaded
reset full
out=$(bash "$S" pull "$V" 2>&1) || fail "(a) pull failed: $out"
delivered || fail "(a) release not on the VM"
! grep -q '^scp' "$W/argv.log" || fail "(a) scp used"
[ "$(cat "$W/dl.count")" = 1 ] || fail "(a) more than one download"
echo "ok - (a) pull on the first try, checksum written by CI"

# (b) slow attempts resume with a fresh URL each time
reset half half full
out=$(bash "$S" pull "$V" 2>&1) || fail "(b) pull failed: $out"
delivered || fail "(b) resumed file differs"
[ "$(cat "$W/api.count")" = 3 ] || fail "(b) expected a fresh URL per attempt"
grep -q -- '-C -' "$W/argv.log" || fail "(b) no resume flag"
echo "ok - (b) slow attempts resume with fresh URLs"

# (c) pull never finishes: exit 3, nothing claimed delivered
reset none none none none none none none none none none none none
set +e; PULL_SECONDS=2 bash "$S" pull "$V" >/dev/null 2>&1; rc=$?; set -e
[ "$rc" = 3 ] || fail "(c) expected exit 3, got $rc"
echo "ok - (c) pull gives up with exit 3 (workflow falls back)"

# (c2) push fallback: scp tar + checksum, verified first
reset
cp "$W/release.tar" "$W/push.tar"; (cd "$W" && sha256sum release.tar > release.sha256)
(cd "$W" && bash "$S" push "$V" >/dev/null 2>&1) || fail "(c2) push failed"
grep -q "^scp .*release.tar .*/$V.tar\$" "$W/argv.log" || fail "(c2) tar not pushed"
[ -f "$W/vm/$V.sha256" ] || fail "(c2) checksum not pushed"
echo "ok - (c2) push sends tar and checksum"

# (d) the signed URL and the token never show up in argv or output
reset half full
out=$(bash "$S" pull "$V" 2>&1) || fail "(d) pull failed"
! grep -q "TOPSECRET\|tok-xyz" "$W/argv.log" || fail "(d) secret in argv"
! printf '%s' "$out" | grep -q "TOPSECRET\|tok-xyz" || fail "(d) secret in output"
echo "ok - (d) signed URL and token stay off argv and logs"

# (e) a download with the wrong bytes is removed and the pull gives up
reset bad bad bad bad bad bad bad bad bad bad
set +e; PULL_SECONDS=2 bash "$S" pull "$V" >/dev/null 2>&1; rc=$?; set -e
[ "$rc" = 3 ] || fail "(e) expected exit 3, got $rc"
[ ! -f "$W/vm/$V.tar" ] || fail "(e) bad file left behind"
echo "ok - (e) checksum mismatch removed, falls back"

# (f) old leftovers of other releases removed, current kept
reset full
echo old > "$W/vm/ffff.tar"; echo old > "$W/vm/ffff.sha256"
node -e 'const t=Date.now()/1000-3*86400;for(const f of process.argv.slice(1))require("fs").utimesSync(f,t,t)' "$W/vm/ffff.tar" "$W/vm/ffff.sha256"
echo fresh > "$W/vm/eeee.tar"
bash "$S" pull "$V" >/dev/null 2>&1 || fail "(f) pull failed"
[ ! -e "$W/vm/ffff.tar" ] && [ ! -e "$W/vm/ffff.sha256" ] || fail "(f) old leftovers kept"
[ -e "$W/vm/eeee.tar" ] && delivered || fail "(f) fresh or current file removed"
echo "ok - (f) leftovers older than a day removed"

# (g) a complete file from an earlier attempt is not downloaded again
reset none
cp "$W/release.tar" "$W/vm/$V.tar"
bash "$S" pull "$V" >/dev/null 2>&1 || fail "(g) pull failed"
[ ! -f "$W/dl.count" ] || fail "(g) downloaded again"
echo "ok - (g) complete file reused"

# (h) GitHub refuses (403/404): give up at once, do not spend the whole pull window
reset full
touch "$W/api.refuse"
set +e; t0=$SECONDS; PULL_SECONDS=30 PULL_RETRY_SLEEP=1 bash "$S" pull "$V" >/dev/null 2>&1; rc=$?; set -e
[ "$rc" = 3 ] && [ $((SECONDS - t0)) -lt 5 ] || fail "(h) expected a quick exit 3, got $rc"
[ "$(cat "$W/api.count")" = 1 ] || fail "(h) retried a refusal"
echo "ok - (h) GitHub refusal falls back at once"

# (i) a download that ends cleanly at the wrong size (e.g. a zip) falls back at once
reset short
set +e; t0=$SECONDS; PULL_SECONDS=30 PULL_RETRY_SLEEP=1 bash "$S" pull "$V" >/dev/null 2>&1; rc=$?; set -e
[ "$rc" = 3 ] && [ $((SECONDS - t0)) -lt 5 ] || fail "(i) expected a quick exit 3, got $rc"
[ ! -f "$W/vm/$V.tar" ] || fail "(i) short file left behind"
echo "ok - (i) clean finish at the wrong size falls back at once"

# (j) a signed URL that could break out of the curl config is never used
reset full
touch "$W/api.badurl"
set +e; PULL_SECONDS=2 bash "$S" pull "$V" >/dev/null 2>&1; rc=$?; set -e
[ "$rc" = 3 ] || fail "(j) expected exit 3, got $rc"
[ ! -f "$W/dl.count" ] || fail "(j) downloaded from an unsafe URL"
echo "ok - (j) unsafe download URL refused"

# (k) push replaces whatever a cut-off pull left (new file, not appended to)
reset
echo partial > "$W/vm/$V.tar"
(cd "$W" && sha256sum release.tar > release.sha256)
(cd "$W" && bash "$S" push "$V" >/dev/null 2>&1) || fail "(k) push failed"
grep -q "^ssh .*rm -f '$W/vm/$V.tar'" "$W/argv.log" || fail "(k) old file not removed first"
cmp -s "$W/vm/$V.tar" "$W/release.tar" || fail "(k) pushed file differs"
echo "ok - (k) push starts from a fresh file"

reset
out=$(bash "$S" apply "$V" 2>&1) || fail "(l) apply failed: $out"
[ "$(cat "$W/order.log")" = "$(printf 'apply\nhealth\nlogin\nhome\nheaders')" ] || fail "(l) warm-up order"
[ "$(grep -c '^ssh .*curl .*--resolve bjeng.app:443:127.0.0.1' "$W/argv.log")" = 3 ] || fail "(l) expected VM probes"
[[ "$out" != *::warning::* ]] || fail "(l) unexpected warning: $out"
echo "ok - (l) warm login and home after apply and health, then check headers"

reset
touch "$W/warm.fail"
out=$(bash "$S" apply "$V" 2>&1) || fail "(m) warm-up blocked apply"
[[ "$out" == *"warm-up failed for /login"*"/home"* ]] || fail "(m) missing warnings: $out"
echo "ok - (m) failed warm-ups only warn"

reset
out=$(CONNECTION=close bash "$S" apply "$V" 2>&1) || fail "(n) stale gateway blocked apply"
[[ "$out" == *"::warning::Liara gateway still sends Connection: close"* ]] || fail "(n) missing gateway warning"
echo "ok - (n) stale gateway only warns"
