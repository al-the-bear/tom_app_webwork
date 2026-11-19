#!/usr/bin/env bash
# Copies probe 3's TomSpecs model and sample into assets/spec/ (untracked):
# run before building when the route-2 YAML step is wanted. Run by a person.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
v0="$here/../../tom_ai/ai_build/tom_som_dart_v0"
cp "$v0/meta/spec_model.meta.json" "$here/assets/spec/spec_model.json"
cp "$v0/documents/meridian_order_management.tomspecs.yaml" "$here/assets/spec/sample.tomspecs.yaml"
echo "copied the model and the sample into assets/spec/"
