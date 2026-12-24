# Optional wrapper around scripts/footprint-infra
.PHONY: init-secrets plan up status logs down diagnose backup

init-secrets:
	./scripts/footprint-infra init-secrets

plan:
	./scripts/footprint-infra plan --components storage/clickhouse

up:
	./scripts/footprint-infra up --components storage/clickhouse

status:
	./scripts/footprint-infra status

logs:
	./scripts/footprint-infra logs storage/clickhouse

down:
	./scripts/footprint-infra down

diagnose:
	./scripts/footprint-infra diagnose

backup:
	./scripts/clickhouse-backup
