#!/usr/bin/env bash
# Renders the PrometheusRule of the chart and runs promtool's rule tests on it.
# Needs helm, promtool and python3 with PyYAML.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p build
helm template t helm/imagepin --namespace tools --set clusterName=prod-1 \
  --set harbor.apiUrl=https://harbor.test/api/v2.0 --show-only templates/prometheusrule.yaml |
  python3 -c "import sys, yaml; d = yaml.safe_load(sys.stdin); yaml.safe_dump({'groups': d['spec']['groups']}, open('build/alert-rules.yaml', 'w'))"
promtool check rules build/alert-rules.yaml
promtool test rules tests/alerts/rules_test.yaml
