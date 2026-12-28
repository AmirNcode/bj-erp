#!/bin/sh
# The only program the home server's SSH key may run (FR-106). Installed by hand as the root-owned
# /usr/local/bin/bj-feedback-gate; a release does NOT update it. authorized_keys names it without an
# argument; the argument exists for tests/deploy/feedback-export.test.sh. The word is compared, never run.
SUDO=${1:-/usr/bin/sudo}
case "${SSH_ORIGINAL_COMMAND-}" in
  export) exec "$SUDO" -n /usr/bin/bash /opt/bj-erp/liara/feedback-export.sh export ;;
  ack) exec "$SUDO" -n /usr/bin/bash /opt/bj-erp/liara/feedback-export.sh ack ;;
esac
echo 'bj-feedback-gate: only "export" and "ack" are allowed' >&2
exit 64
