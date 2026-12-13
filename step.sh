#!/usr/bin/env bash
# Bitrise entry point. Bitrise steps run from a bash toolkit, so this only starts main.rb.
set -e
THIS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ruby "$THIS_DIR/main.rb"
