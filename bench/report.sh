#!/bin/sh
set -eu
exec sh "$(dirname "$0")/native.sh" bench_harness.report.main "$@"
