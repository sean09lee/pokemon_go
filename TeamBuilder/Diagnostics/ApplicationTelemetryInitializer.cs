using System.Diagnostics;
using OpenTelemetry;
using OpenTelemetry.Logs;

namespace TeamBuilder.Diagnostics;

public static class ApplicationTelemetryInitializer
{
    public static string BootId { get; } = Guid.NewGuid().ToString("N");
    public static string InstanceId { get; } = Environment.GetEnvironmentVariable("WEBSITE_INSTANCE_ID") ?? Environment.MachineName;
}

public sealed class ApplicationActivityProcessor : BaseProcessor<Activity>
{
    public override void OnEnd(Activity activity)
    {
        if (activity.GetTagItem("BootId") is null) activity.SetTag("BootId", ApplicationTelemetryInitializer.BootId);
        if (activity.GetTagItem("ProcessId") is null) activity.SetTag("ProcessId", Environment.ProcessId.ToString());
        if (activity.GetTagItem("InstanceId") is null) activity.SetTag("InstanceId", ApplicationTelemetryInitializer.InstanceId);
    }
}

public sealed class ApplicationLogProcessor : BaseProcessor<LogRecord>
{
    public override void OnEnd(LogRecord record)
    {
        var attributes = record.Attributes?.ToList() ?? [];
        if (!attributes.Any(item => item.Key == "BootId")) attributes.Add(new("BootId", ApplicationTelemetryInitializer.BootId));
        if (!attributes.Any(item => item.Key == "ProcessId")) attributes.Add(new("ProcessId", Environment.ProcessId.ToString()));
        if (!attributes.Any(item => item.Key == "InstanceId")) attributes.Add(new("InstanceId", ApplicationTelemetryInitializer.InstanceId));
        record.Attributes = attributes;
    }
}