namespace TeamBuilder.Migrator;

public sealed record MigratorCommand(bool Reset, MigrationTarget? Target)
{
    public static bool TryParse(string[] args, out MigratorCommand? command)
    {
        command = null;
        if (args is ["--apply"])
        {
            command = new(false, null);
            return true;
        }

        if (args.Length != 4 || (args[0] != "--apply" && args[0] != "--reset") ||
            (args[1] != "dev" && args[1] != "test" && args[1] != "prod") ||
            (args[0] == "--reset" && args[1] == "prod") ||
            string.IsNullOrWhiteSpace(args[2]) || string.IsNullOrWhiteSpace(args[3]))
            return false;

        command = new(args[0] == "--reset", new(args[1], args[2], args[3]));
        return true;
    }
}
