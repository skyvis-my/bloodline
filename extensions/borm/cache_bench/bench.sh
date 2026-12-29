#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$here/../../.." && pwd)
caller=$PWD
cd "$here"
exec blood run cachebench.main -- "$root" "$caller" "$@"
