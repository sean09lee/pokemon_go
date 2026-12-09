using Microsoft.ApplicationInsights.AspNetCore.Extensions;
using Microsoft.AspNetCore.Components.Server.Circuits;
using OpenTelemetry.Logs;
using OpenTelemetry.Trace;
using TeamBuilder.Diagnostics;

namespace TeamBuilder.Extensions;

public static class TelemetryRegistration
{
    public static void AddApplicationTelemetry(this IServiceCollection services, IConfiguration configuration)
    {
        services.AddApplicationInsightsTelemetry(configuration);
        services.Configure<ApplicationInsightsServiceOptions>(options =>
        {
            if (!configuration.GetValue("ApplicationInsights:EnableAdaptiveSampling", false))
                options.SamplingRatio = 1.0f;
        });
        services.Configure<OpenTelemetryLoggerOptions>(options => options.IncludeScopes = true);
        services.ConfigureOpenTelemetryTracerProvider((_, builder) => builder.AddProcessor(new ApplicationActivityProcessor()));
        services.ConfigureOpenTelemetryLoggerProvider((_, builder) => builder.AddProcessor(new ApplicationLogProcessor()));
        services.AddScoped<CircuitHandler, CircuitTraceHandler>();
        services.AddLogging(logging =>
        {
            logging.AddFilter("TeamBuilder", LogLevel.Information);
            logging.AddFilter<OpenTelemetryLoggerProvider>("TeamBuilder", LogLevel.Information);
            logging.AddFilter<OpenTelemetryLoggerProvider>("Microsoft.AspNetCore.Components.Server.Circuits", LogLevel.Information);
            logging.AddFilter<OpenTelemetryLoggerProvider>("Microsoft.AspNetCore.Http.Connections", LogLevel.Information);
            logging.AddFilter<OpenTelemetryLoggerProvider>("Microsoft.AspNetCore.SignalR", LogLevel.Warning);
        });
    }

    public static void AddApplicationLifecycleTracing(this WebApplication app)
    {
        var logger = app.Services.GetRequiredService<ILoggerFactory>().CreateLogger("TeamBuilder.Diagnostics.Lifecycle");
        app.Lifetime.ApplicationStarted.Register(() =>
        {
            if (logger.IsEnabled(LogLevel.Information))
                logger.LogInformation(
                    "Application started: boot {BootId}; instance {InstanceId}; process {ProcessId}; web process working set {WorkingSetMB} MB",
                    ApplicationTelemetryInitializer.BootId, ApplicationTelemetryInitializer.InstanceId,
                    Environment.ProcessId, Environment.WorkingSet / (1024 * 1024));
        });
        app.Lifetime.ApplicationStopping.Register(() =>
        {
            if (logger.IsEnabled(LogLevel.Warning))
                logger.LogWarning("Application stopping: boot {BootId}", ApplicationTelemetryInitializer.BootId);
        });
        app.Lifetime.ApplicationStopped.Register(() =>
        {
            if (logger.IsEnabled(LogLevel.Information))
                logger.LogInformation("Application stopped: boot {BootId}", ApplicationTelemetryInitializer.BootId);
        });
    }
}