#!/bin/sh
# Run the Neovim suites one at a time (they are timing-sensitive), from any directory:
#   nvim/tests/run.sh [name...]      e.g. nvim/tests/run.sh testing markdown
cd "$(dirname "$0")/../.." || exit 1
[ $# -gt 0 ] || set -- configuration performance format copilot transforms test_output markdown playwright node_test dotnet_test webapp dadbod testing
NVIM_LOG_FILE="$(mktemp)"
export NVIM_LOG_FILE
trap 'rm -f "$NVIM_LOG_FILE"' EXIT
status=0
for name; do
  echo "== $name"
  case $name in
    dadbod) python3 nvim/tests/dadbod.py ;;
    *) timeout 160 nvim --headless -u NONE -i NONE -l "nvim/tests/$name.lua" ;;
  esac || { status=1; echo "FAIL: $name"; }
  echo
done
exit $status
