#!/bin/sh
set -eu
cd "$(dirname "$0")/../../.."
mkdir -p bin
blood pkg fetch
blood build sample.chains.main --release -o bin/chains
blood build sample.chain_probe.main --release -o bin/chain-probe
