#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Authenticated SELECT 1. Password is read from a mounted client config, not argv.
set -eu
exec clickhouse-client --config-file /etc/clickhouse-client/footprint-health.xml --query "SELECT 1"
