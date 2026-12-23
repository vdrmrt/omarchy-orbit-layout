#!/bin/bash
set -eu
cd "$(dirname "$0")"
exec python3 setup.py "$(basename "$0" .sh)" "$@"
