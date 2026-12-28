#!/bin/bash
set -uo pipefail
printf x | bash -c 'exit 0'
echo "control-early rc=$?"
printf x | bash -c 'cat >/dev/null'
echo "control-reads rc=$?"
