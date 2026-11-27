-- Run against the dedicated lab database; not against a production system.
-- Set @UseOptimized to 1 after the group has reviewed the proposed fix.
SET NOCOUNT ON;

DECLARE @UseOptimized bit = 0;
DECLARE @Repetitions int = 60;
DECLARE @TargetDay date =
    (SELECT TargetDay FROM bootcamp.Scenario WHERE ScenarioId = 1);
DECLARE @Checksum bigint = 0;
DECLARE @Run int = 0;

IF @TargetDay IS NULL
    THROW 51005, 'Run 00-setup.sql in the selected database first.', 1;
IF @Repetitions NOT BETWEEN 1 AND 1000
    THROW 51006, 'Keep the workload between 1 and 1000 repetitions.', 1;

WHILE @Run < @Repetitions
BEGIN
    IF @UseOptimized = 1
    BEGIN
        SELECT /* checkout-lab: optimized workload */
               @Checksum = COALESCE(SUM(CONVERT(bigint, OrderId)), 0)
        FROM
        (
            SELECT TOP (25) OrderId
            FROM bootcamp.CheckoutOrders
            WHERE Status = 'Paid'
              AND OrderedUtc >= @TargetDay
              AND OrderedUtc < DATEADD(day, 1, @TargetDay)
            ORDER BY OrderTotal DESC, OrderId DESC
        ) AS RecentPaid;
    END
    ELSE
    BEGIN
        SELECT /* checkout-lab: baseline workload */
               @Checksum = COALESCE(SUM(CONVERT(bigint, OrderId)), 0)
        FROM
        (
            SELECT TOP (25) OrderId
            FROM bootcamp.CheckoutOrders
            WHERE Status = 'Paid'
              AND DATEDIFF(day, OrderedUtc, @TargetDay) = 0
            ORDER BY OrderTotal DESC, OrderId DESC
        ) AS RecentPaid;
    END;
    SET @Run += 1;
END;

SELECT CASE WHEN @UseOptimized = 1 THEN 'optimized' ELSE 'baseline' END AS Variant,
       @Repetitions AS Executions,
       @TargetDay AS ScenarioDayUtc,
       @Checksum AS LastResultChecksum;
