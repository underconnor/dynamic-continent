#!/bin/bash
set -euo pipefail
project_dir=$(cd "$(dirname "$0")/.." && pwd)
source "$project_dir/scripts/install-usage-agent-common.sh"
install_usage_provider claude-usage
