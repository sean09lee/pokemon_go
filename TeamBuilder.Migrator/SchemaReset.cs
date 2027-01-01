namespace TeamBuilder.Migrator;

public static class SchemaReset
{
    // Run inside one SQL Server transaction. An application lock coordinates only cooperating callers;
    // operators must exclude other schema writers for the entire reset.
    public const string Sql = """
        SET XACT_ABORT ON;
        IF DB_ID() <= 4 OR DB_NAME() IN (N'master', N'model', N'msdb', N'tempdb', N'mssqlsystemresource', N'distribution')
            THROW 51000, 'Reset of a system database is forbidden.', 1;
        IF IS_MEMBER(N'db_owner') <> 1 OR IS_MEMBER(N'db_owner') IS NULL
            THROW 51001, 'Reset requires db_owner for complete metadata visibility and DDL permissions.', 1;

        DECLARE @lockResult int;
        EXEC @lockResult = sys.sp_getapplock @Resource = N'TeamBuilder.SchemaReset', @LockMode = 'Exclusive',
            @LockOwner = 'Transaction', @LockTimeout = 0;
        IF @lockResult < 0
            THROW 51002, 'Another cooperating schema reset is running.', 1;

        IF EXISTS (SELECT 1 FROM sys.objects WHERE is_ms_shipped = 0 AND type NOT IN ('U', 'PK', 'UQ', 'F', 'C', 'D'))
            OR EXISTS (SELECT 1 FROM sys.triggers WHERE parent_class = 0 AND is_ms_shipped = 0)
            THROW 51003, 'Reset refused: unsupported objects such as views, procedures, functions, synonyms, sequences or triggers exist.', 1;
        IF EXISTS (SELECT 1 FROM sys.tables WHERE is_ms_shipped = 0 AND
            (temporal_type <> 0 OR is_memory_optimized = 1 OR is_filetable = 1 OR is_tracked_by_cdc = 1 OR
             is_replicated = 1 OR is_merge_published = 1 OR is_sync_tran_subscribed = 1 OR is_node = 1 OR is_edge = 1 OR ledger_type <> 0))
            OR EXISTS (SELECT 1 FROM sys.change_tracking_tables)
            OR EXISTS (SELECT 1 FROM sys.fulltext_indexes)
            THROW 51004, 'Reset refused: an unsupported table feature exists.', 1;

        DECLARE @statement nvarchar(max);
        DECLARE foreign_keys CURSOR LOCAL STATIC READ_ONLY FOR
            SELECT N'ALTER TABLE ' + QUOTENAME(SCHEMA_NAME(t.schema_id)) + N'.' + QUOTENAME(t.name) +
                N' DROP CONSTRAINT ' + QUOTENAME(f.name)
            FROM sys.foreign_keys AS f JOIN sys.tables AS t ON f.parent_object_id = t.object_id
            WHERE t.is_ms_shipped = 0;
        OPEN foreign_keys;
        FETCH NEXT FROM foreign_keys INTO @statement;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            EXEC sys.sp_executesql @statement;
            FETCH NEXT FROM foreign_keys INTO @statement;
        END;
        CLOSE foreign_keys;
        DEALLOCATE foreign_keys;

        DECLARE user_tables CURSOR LOCAL STATIC READ_ONLY FOR
            SELECT N'DROP TABLE ' + QUOTENAME(SCHEMA_NAME(schema_id)) + N'.' + QUOTENAME(name)
            FROM sys.tables WHERE is_ms_shipped = 0;
        OPEN user_tables;
        FETCH NEXT FROM user_tables INTO @statement;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            EXEC sys.sp_executesql @statement;
            FETCH NEXT FROM user_tables INTO @statement;
        END;
        CLOSE user_tables;
        DEALLOCATE user_tables;
        """;
}
