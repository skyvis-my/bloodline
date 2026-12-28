#!/bin/sh
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
flow=$(cd "${BLOODFLOW_ROOT:?Set BLOODFLOW_ROOT to the Bloodflow checkout}" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
cp -R "$root/bloodline" "$root/integrations/bloodflow" "$flow/postgres" "$flow/codecs" .
cat >workspace.blood <<'WORK'
Workspace {
    toolchain: "0.0.25"
    members: ["bloodline", "bloodflow", "postgres", "codecs"]
    grants: [
        Grant { via: ["http", "schedule"], caps: [.Clock] }
        Grant { via: ["http", "tls"], caps: [.Fs] }
        Grant { via: ["http", "tls.io"], caps: [.Fs, .Net] }
    ]
}
WORK
blood pkg lock
blood pkg fetch
blood build flow_export.main --release -o export
blood build flow_export.probe.main --release -o probe
blood check
blood lint
"$flow/tools/with-postgres" --tcp ./probe "$@"
