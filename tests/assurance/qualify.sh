#!/bin/sh
# Local qualification only. Keys must be supplied independently of the report.
set -eu
umask 077
if [ "$#" -ne 2 ]; then
    echo 'usage: sh tests/assurance/qualify.sh PRIVATE_KEY TRUSTED_PUBLIC_KEY' >&2
    exit 2
fi
cd "$(dirname "$0")/../.."
mkdir -p bin
candidate=bin/assurance-sample
required=artifact,signature,policy,contracts,tests,sbom,authorization,privacy,quality,deployment,component.isolation,component.controls,component.recovery
blood build sample.main --release -o "$candidate" >&2
./bloodline-cli evidence check --artifact "$candidate" --sign-key "$1" --require "$required" >&2
./bloodline-cli evidence verify --artifact "$candidate" --public-key "$2" --require "$required" >&2
./bloodline-cli evidence export --artifact "$candidate" --public-key "$2" --profile all
