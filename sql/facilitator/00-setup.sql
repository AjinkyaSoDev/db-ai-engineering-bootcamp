-- Run only against a dedicated Azure SQL Database (or an isolated SQL Server test DB).
-- This creates 300,000 synthetic orders; it does not change Query Store settings.
SET NOCOUNT ON;

IF DB_NAME() IN (N'master', N'model', N'msdb', N'tempdb')
    THROW 51000, 'Connect to a dedicated user database, not a system database.', 1;
IF SCHEMA_ID(N'bootcamp') IS NOT NULL
    THROW 51001, 'The bootcamp schema already exists. Inspect it before rerunning setup.', 1;
GO

CREATE SCHEMA bootcamp;
GO

CREATE TABLE bootcamp.Scenario
(
    ScenarioId int NOT NULL
        CONSTRAINT PK_BootcampScenario PRIMARY KEY
        CONSTRAINT CK_BootcampScenario_OneRow CHECK (ScenarioId = 1),
    TargetDay date NOT NULL
);

CREATE TABLE bootcamp.CheckoutOrders
(
    OrderId int NOT NULL CONSTRAINT PK_BootcampCheckoutOrders PRIMARY KEY CLUSTERED,
    CustomerId int NOT NULL,
    OrderedUtc datetime2(0) NOT NULL,
    Status varchar(12) NOT NULL,
    OrderTotal decimal(10, 2) NOT NULL
);

DECLARE @TargetDay date = DATEADD(day, -1, CONVERT(date, SYSUTCDATETIME()));
INSERT bootcamp.Scenario (ScenarioId, TargetDay) VALUES (1, @TargetDay);

WITH Digit AS
(
    SELECT d FROM (VALUES (0), (1), (2), (3), (4),
                          (5), (6), (7), (8), (9)) AS v(d)
),
Numbers AS
(
    SELECT TOP (300000)
        CONVERT(int, ROW_NUMBER() OVER
            (ORDER BY a.d, b.d, c.d, d.d, e.d, f.d) - 1) AS n
    FROM Digit AS a
    CROSS JOIN Digit AS b
    CROSS JOIN Digit AS c
    CROSS JOIN Digit AS d
    CROSS JOIN Digit AS e
    CROSS JOIN Digit AS f
)
INSERT bootcamp.CheckoutOrders (OrderId, CustomerId, OrderedUtc, Status, OrderTotal)
SELECT n + 1,
       100000 + (n % 25000),
       DATEADD(second, (n * 187) % 86400,
           DATEADD(day, -(n % 90), CONVERT(datetime2(0), @TargetDay))),
       CASE WHEN n % 7 < 5 THEN 'Paid' ELSE 'Other' END,
       CONVERT(decimal(10, 2), 20 + (n % 20000) / 100.0)
FROM Numbers;

CREATE INDEX IX_Bootcamp_Checkout_Status_Ordered
    ON bootcamp.CheckoutOrders (Status, OrderedUtc DESC)
    INCLUDE (CustomerId, OrderTotal);

IF (SELECT COUNT_BIG(*) FROM bootcamp.CheckoutOrders) <> 300000
    THROW 51002, 'Order generation produced an unexpected row count.', 1;
IF NOT EXISTS
(
    SELECT 1 FROM bootcamp.CheckoutOrders
    WHERE Status = 'Paid'
      AND OrderedUtc >= @TargetDay
      AND OrderedUtc < DATEADD(day, 1, @TargetDay)
)
    THROW 51003, 'The target day has no paid orders.', 1;

SELECT DB_NAME() AS DatabaseName,
       @TargetDay AS ScenarioDayUtc,
       COUNT_BIG(*) AS TotalOrders,
       SUM(CASE WHEN Status = 'Paid' AND OrderedUtc >= @TargetDay
                    AND OrderedUtc < DATEADD(day, 1, @TargetDay)
                THEN 1 ELSE 0 END) AS PaidOnScenarioDay
FROM bootcamp.CheckoutOrders;
GO
