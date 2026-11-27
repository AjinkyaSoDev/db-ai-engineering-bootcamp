-- Optional, deliberate teardown of only this lab's named objects.
-- Change the flag to 1 only after checking the database name.
SET NOCOUNT ON;
DECLARE @ConfirmCleanup bit = 0;
IF @ConfirmCleanup <> 1
    THROW 51010, 'Cleanup paused. Inspect the database and set @ConfirmCleanup = 1.', 1;
IF DB_NAME() IN (N'master', N'model', N'msdb', N'tempdb')
    THROW 51011, 'Refusing cleanup in a system database.', 1;
IF OBJECT_ID(N'bootcamp.CheckoutOrders', N'U') IS NULL
   OR OBJECT_ID(N'bootcamp.Scenario', N'U') IS NULL
    THROW 51012, 'Expected lab objects are missing. Inspect before cleanup.', 1;

DROP TABLE bootcamp.CheckoutOrders;
DROP TABLE bootcamp.Scenario;
DROP SCHEMA bootcamp;
SELECT DB_NAME() AS CleanedDatabase, 'Only the bootcamp schema was removed' AS Result;
