using System.Diagnostics;
using Microsoft.ApplicationInsights.AspNetCore.Extensions;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using OpenTelemetry;
using OpenTelemetry.Logs;
using TeamBuilder.Diagnostics;
using TeamBuilder.Extensions;

namespace TeamBuilder.Tests;

public class ApplicationTelemetryTests
{
    [Fact]
    public void ActivityProcessorAddsApplicationDimensionsWithoutReplacingExistingValues()
    {
        using var activity = new Activity("request");
        activity.SetTag("BootId", "existing");

        new ApplicationActivityProcessor().OnEnd(activity);

        Assert.Equal("existing", activity.GetTagItem("BootId"));
        Assert.Equal(Environment.ProcessId.ToString(), activity.GetTagItem("ProcessId"));
        Assert.Equal(ApplicationTelemetryInitializer.InstanceId, activity.GetTagItem("InstanceId"));
    }

    [Fact]
    public void LogProcessorAddsDimensionsAndPreservesStructuredLogValues()
    {
        var capture = new CaptureLogProcessor();
        using var factory = LoggerFactory.Create(builder => builder.AddOpenTelemetry(options =>
        {
            options.AddProcessor(new ApplicationLogProcessor());
            options.AddProcessor(capture);
        }));

        var logger = factory.CreateLogger("test");
        if (logger.IsEnabled(LogLevel.Information))
            logger.LogInformation("Request {RequestId}", "abc");

        Assert.Equal("abc", capture.Attributes["RequestId"]);
        Assert.Equal(ApplicationTelemetryInitializer.BootId, capture.Attributes["BootId"]);
        Assert.Equal(Environment.ProcessId.ToString(), capture.Attributes["ProcessId"]);
        Assert.Equal(ApplicationTelemetryInitializer.InstanceId, capture.Attributes["InstanceId"]);
    }

    [Theory]
    [InlineData(false, 1.0f)]
    [InlineData(true, null)]
    public void RegistrationConfiguresSamplingAndIncludesScopes(bool adaptiveSampling, float? expectedRatio)
    {
        var configuration = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["ApplicationInsights:EnableAdaptiveSampling"] = adaptiveSampling.ToString()
        }).Build();
        var services = new ServiceCollection();
        services.AddLogging();
        services.AddApplicationTelemetry(configuration);
        using var provider = services.BuildServiceProvider();

        Assert.Equal(expectedRatio, provider.GetRequiredService<IOptions<ApplicationInsightsServiceOptions>>().Value.SamplingRatio);
        Assert.True(provider.GetRequiredService<IOptions<OpenTelemetryLoggerOptions>>().Value.IncludeScopes);
    }

    [Fact]
    public void RegistrationReadsApplicationInsightsConnectionStringFromConfiguration()
    {
        const string connectionString = "InstrumentationKey=00000000-0000-0000-0000-000000000001;IngestionEndpoint=https://example.invalid/";
        var configuration = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["ApplicationInsights:ConnectionString"] = connectionString
        }).Build();
        var services = new ServiceCollection();
        services.AddLogging();
        services.AddApplicationTelemetry(configuration);
        using var provider = services.BuildServiceProvider();

        Assert.Equal(connectionString, provider.GetRequiredService<IOptions<ApplicationInsightsServiceOptions>>().Value.ConnectionString);
    }

    private sealed class CaptureLogProcessor : BaseProcessor<LogRecord>
    {
        public Dictionary<string, object?> Attributes { get; private set; } = [];

        public override void OnEnd(LogRecord record)
        {
            Attributes = record.Attributes!.ToDictionary(pair => pair.Key, pair => pair.Value);
        }
    }
}
