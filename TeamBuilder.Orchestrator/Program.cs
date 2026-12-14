using Azure.AI.AgentServer.Invocations;
using TeamBuilder.Configurations.Extensions;
using TeamBuilder.Data.Constants;
using TeamBuilder.Orchestrator.Extensions;
using TeamBuilder.Orchestrator.Hosting;

var builder = WebApplication.CreateBuilder(args);
var services = builder.Services;
var configuration = builder.Configuration;
var localSqlConnection = configuration.GetConnectionString(DatabaseConstants.LocalSqlConnectionString);
var useLocalSql = builder.Environment.IsDevelopment() && configuration.IsLocalLabel();

// Add controllers
services.AddControllers();

// Foundry supplies the hosted agent configuration directly through environment variables.
if (string.IsNullOrWhiteSpace(configuration["FOUNDRY_PROJECT_ENDPOINT"]))
{
    services.AddAppConfiguration(configuration, builder.Environment);
}
configuration.ApplyOverride(localSqlConnection, useLocalSql);

// Add services
services.AddOrchestratorServices();
services.AddInvocationsServer();
services.AddScoped<InvocationHandler, OrchestratorInvocationHandler>();

// Add logging
services.AddLogging();

// Add Swagger/OpenAPI
services.AddEndpointsApiExplorer();
services.AddSwaggerGen();

var app = builder.Build();

// Enable Swagger/OpenAPI
if (app.Environment.IsDevelopment())
{
    app.UseSwagger();
    app.UseSwaggerUI();

    // Redirect root to Swagger
    app.MapGet("/", () => Results.Redirect("/swagger/index.html"))
        .WithName("Root")
        .DisableAntiforgery();
}

if (string.IsNullOrWhiteSpace(configuration["FOUNDRY_PROJECT_ENDPOINT"]))
{
    app.UseHttpsRedirection();
}
app.UseAuthorization();
app.MapControllers();
app.MapInvocationsServer();
app.MapGet("/readiness", () => Results.Ok());

// Health check endpoint
app.MapGet("/health", () => Results.Ok(new { status = "healthy" }))
    .WithName("Health")
    .DisableAntiforgery();

app.Run();
