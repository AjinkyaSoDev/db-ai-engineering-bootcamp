-- Azure SQL track, step 2: find the statement behind the resource signal (read-only).
-- Database Hub shows estate-level signals; Query Store identifies the SQL statement.
-- Query Store history can lag. Use 01-baseline.sql and 03-optimize-and-prove.sql for immediate IO.
-- VS Code alternative: right-click the database > Open Query Performance Dashboard (Preview).
SET NOCOUNT ON;

SELECT DB_NAME() AS DatabaseName,
       actual_state_desc, desired_state_desc, readonly_reason
FROM sys.database_query_store_options;

SELECT i.name AS IndexName, c.name AS ColumnName,
       ic.key_ordinal AS KeyPosition, ic.is_included_column AS IsIncluded
FROM sys.indexes AS i
JOIN sys.index_columns AS ic
  ON ic.object_id = i.object_id AND ic.index_id = i.index_id
JOIN sys.columns AS c
  ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE i.object_id = OBJECT_ID(N'bootcamp.CheckoutOrders')
ORDER BY i.index_id, ic.key_ordinal, ic.index_column_id;

SELECT TOP (20)
       q.query_id,
       p.plan_id,
       CASE WHEN MAX(CASE WHEN t.query_sql_text LIKE N'%DATEDIFF(day,%'
                          THEN 1 ELSE 0 END) = 1
            THEN 'baseline' ELSE 'optimized' END AS Variant,
       SUM(rs.count_executions) AS Executions,
       CONVERT(decimal(18, 2),
           SUM(rs.count_executions * rs.avg_duration)
           / NULLIF(SUM(rs.count_executions), 0) / 1000.0) AS AvgDurationMs,
       CONVERT(decimal(18, 1),
           SUM(rs.count_executions * rs.avg_logical_io_reads)
           / NULLIF(SUM(rs.count_executions), 0)) AS AvgLogicalReads,
       CONVERT(datetime2(0), MAX(rs.last_execution_time)) AS LastExecutionUtc,
       MAX(LEFT(t.query_sql_text, 220)) AS QueryExcerpt
FROM sys.query_store_query_text AS t
JOIN sys.query_store_query AS q ON q.query_text_id = t.query_text_id
JOIN sys.query_store_plan AS p ON p.query_id = q.query_id
JOIN sys.query_store_runtime_stats AS rs ON rs.plan_id = p.plan_id
WHERE t.query_sql_text LIKE N'%bootcamp.CheckoutOrders%'
  AND t.query_sql_text LIKE N'%checkout-lab:%'
  AND t.query_sql_text NOT LIKE N'%sys.query_store_%'
  AND rs.execution_type = 0
GROUP BY q.query_id, p.plan_id
ORDER BY MAX(rs.last_execution_time) DESC;
