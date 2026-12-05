using OpenTelemetry.Resources;
using OpenTelemetry.Trace;
using Voting.Worker;

var builder = Host.CreateApplicationBuilder(args);

builder.Services.AddOpenTelemetry()
    .ConfigureResource(r => r.AddService(
        serviceName: "worker",
        serviceNamespace: Environment.GetEnvironmentVariable("OTEL_SERVICE_NAMESPACE") ?? "voting-app"))
    .WithTracing(t =>
    {
        t.AddHttpClientInstrumentation();
        var endpoint = Environment.GetEnvironmentVariable("OTEL_EXPORTER_OTLP_ENDPOINT");
        if (!string.IsNullOrWhiteSpace(endpoint))
        {
            t.AddOtlpExporter(o => o.Endpoint = new Uri(endpoint));
        }
    });

builder.Services.AddHostedService<VoteProcessor>();
builder.Services.AddSingleton<MetricsServer>();

var host = builder.Build();
host.Services.GetRequiredService<MetricsServer>().Start();
await host.RunAsync();
