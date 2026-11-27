-- Azure SQL track, step 1: observe the slow checkout query (read-only).
-- VS Code (MSSQL extension): select "Enable Actual Plan" on the editor toolbar, then Run.
--   Logical reads appear in the Messages tab when the setting mssql.query.statisticsIO is on.
-- SSMS: press Ctrl+M (Include Actual Execution Plan) before executing.
-- Record logical reads, elapsed time and the plan operator that reads CheckoutOrders.
SET NOCOUNT ON;
SET STATISTICS IO ON;
SET STATISTICS TIME ON;

DECLARE @TargetDay date =
    (SELECT TargetDay FROM bootcamp.Scenario WHERE ScenarioId = 1);
IF @TargetDay IS NULL
    THROW 51004, 'The lab database is not seeded yet. Ask your facilitator.', 1;

SELECT /* checkout-lab: baseline */ TOP (25)
       OrderId, CustomerId, OrderedUtc, OrderTotal
FROM bootcamp.CheckoutOrders
WHERE Status = 'Paid'
  AND DATEDIFF(day, OrderedUtc, @TargetDay) = 0
ORDER BY OrderTotal DESC, OrderId DESC;

SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
