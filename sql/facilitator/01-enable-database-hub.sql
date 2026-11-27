-- Azure SQL facilitator step 1: turn on Database Hub performance monitoring for this database.
-- Run in the user database (not master) as the Entra admin:
--   python scripts/run_sql.py --engine sql --file sql/facilitator/01-enable-database-hub.sql
-- Also requires the Microsoft.Sql resource provider to be registered in the subscription.
IF EXISTS (
    SELECT 1 FROM sys.extended_properties
    WHERE class = 0 AND name = N'MS_EnablePerformanceMonitoringPreview'
)
    EXEC sys.sp_updateextendedproperty
        @name = N'MS_EnablePerformanceMonitoringPreview', @value = N'true';
ELSE
    EXEC sys.sp_addextendedproperty
        @name = N'MS_EnablePerformanceMonitoringPreview', @value = N'true';
GO

SELECT name, value FROM sys.extended_properties
WHERE class = 0 AND name = N'MS_EnablePerformanceMonitoringPreview';

SELECT actual_state_desc AS query_store_state, query_capture_mode_desc
FROM sys.database_query_store_options;
