-- Azure SQL track, step 3: test the rewrite and prove it returns the same rows (read-only).
-- Compare logical reads and the actual plan with 01-baseline.sql.
SET NOCOUNT ON;
DECLARE @TargetDay date =
    (SELECT TargetDay FROM bootcamp.Scenario WHERE ScenarioId = 1);
IF @TargetDay IS NULL
    THROW 51007, 'The lab database is not seeded yet. Ask your facilitator.', 1;

SET STATISTICS IO ON;
SET STATISTICS TIME ON;

SELECT /* checkout-lab: optimized */ TOP (25)
       OrderId, CustomerId, OrderedUtc, OrderTotal
FROM bootcamp.CheckoutOrders
WHERE Status = 'Paid'
  AND OrderedUtc >= @TargetDay
  AND OrderedUtc < DATEADD(day, 1, @TargetDay)
ORDER BY OrderTotal DESC, OrderId DESC;

SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;

DECLARE @Baseline TABLE
(
    OrderId int PRIMARY KEY,
    CustomerId int,
    OrderedUtc datetime2(0),
    OrderTotal decimal(10, 2)
);
DECLARE @Optimized TABLE
(
    OrderId int PRIMARY KEY,
    CustomerId int,
    OrderedUtc datetime2(0),
    OrderTotal decimal(10, 2)
);

INSERT @Baseline
SELECT TOP (25) OrderId, CustomerId, OrderedUtc, OrderTotal
FROM bootcamp.CheckoutOrders
WHERE Status = 'Paid'
  AND DATEDIFF(day, OrderedUtc, @TargetDay) = 0
ORDER BY OrderTotal DESC, OrderId DESC;

INSERT @Optimized
SELECT TOP (25) OrderId, CustomerId, OrderedUtc, OrderTotal
FROM bootcamp.CheckoutOrders
WHERE Status = 'Paid'
  AND OrderedUtc >= @TargetDay
  AND OrderedUtc < DATEADD(day, 1, @TargetDay)
ORDER BY OrderTotal DESC, OrderId DESC;

IF (SELECT COUNT(*) FROM @Baseline) <> 25
    THROW 51008, 'The baseline did not return 25 rows; revisit the sample data.', 1;

IF EXISTS
(
    SELECT OrderId, CustomerId, OrderedUtc, OrderTotal FROM @Baseline
    EXCEPT
    SELECT OrderId, CustomerId, OrderedUtc, OrderTotal FROM @Optimized
)
OR EXISTS
(
    SELECT OrderId, CustomerId, OrderedUtc, OrderTotal FROM @Optimized
    EXCEPT
    SELECT OrderId, CustomerId, OrderedUtc, OrderTotal FROM @Baseline
)
    THROW 51009, 'The rewrite changed the selected rows.', 1;

SELECT 'PASS: both queries return the same 25 orders' AS CorrectnessCheck,
       (SELECT COUNT(*) FROM @Optimized) AS VerifiedRows;
