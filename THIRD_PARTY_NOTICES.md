# Сторонние компоненты

| Component | Version | License | Notes |
|---|---|---|---|
| clickhouse/clickhouse-server | 25.8.12.129 (`sha256:356f0bbb1c4bade74ca32637e944d8f42109d18f13c51f991ba334f0f0749d20`) | Apache-2.0 | runtime image for `deploy/components/storage/clickhouse` |
| busybox | 1.37.0 | GPL-2.0 | used only in infrastructure composition tests, not a product component |

Apache-2.0 of Footprint does not relicense ClickHouse or BusyBox. Retain their notices in downstream distributions. SBOM is formed at release.
