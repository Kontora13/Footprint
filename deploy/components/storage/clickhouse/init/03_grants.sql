-- Privileges for roles. Users receive these roles after CREATE USER IF NOT EXISTS.
-- Do not GRANT ALL to importer, viewer or health.

GRANT ALL ON footprint.* TO footprint_admin;
GRANT SELECT ON system.parts TO footprint_admin;
GRANT SELECT ON system.merges TO footprint_admin;
GRANT SELECT ON system.query_log TO footprint_admin;
GRANT SELECT ON system.disks TO footprint_admin;
GRANT SELECT ON system.metrics TO footprint_admin;
GRANT SELECT ON system.asynchronous_metrics TO footprint_admin;
GRANT SELECT ON system.processes TO footprint_admin;
GRANT SELECT ON system.tables TO footprint_admin;
GRANT SELECT ON system.databases TO footprint_admin;

GRANT CREATE, ALTER, DROP, TRUNCATE, INSERT, SELECT ON footprint.* TO footprint_migration;

GRANT INSERT, SELECT ON footprint.* TO footprint_importer;

GRANT SELECT ON footprint.* TO footprint_viewer;

CREATE SETTINGS PROFILE IF NOT EXISTS footprint_viewer_limits
    SETTINGS
        readonly = 1,
        max_result_rows = 100000,
        max_result_bytes = 104857600,
        max_execution_time = 60,
        max_memory_usage = 2000000000
    TO footprint_viewer;

CREATE SETTINGS PROFILE IF NOT EXISTS footprint_importer_limits
    SETTINGS
        max_execution_time = 300,
        max_memory_usage = 4000000000
    TO footprint_importer;
