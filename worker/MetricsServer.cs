using System.Net;
using Prometheus;

namespace Voting.Worker;

/// <summary>Exposes Prometheus metrics on :9091/metrics for scraping.</summary>
public sealed class MetricsServer : IDisposable
{
    private readonly HttpListener _listener = new();
    private readonly ILogger<MetricsServer> _logger;
    private CancellationTokenSource? _cts;

    public MetricsServer(ILogger<MetricsServer> logger)
    {
        _logger = logger;
        var port = Environment.GetEnvironmentVariable("METRICS_PORT") ?? "9091";
        _listener.Prefixes.Add($"http://+:{port}/");
    }

    public void Start()
    {
        _cts = new CancellationTokenSource();
        _listener.Start();
        _ = Task.Run(() => LoopAsync(_cts.Token));
        _logger.LogInformation("Metrics listening on {Prefixes}", string.Join(",", _listener.Prefixes));
    }

    private async Task LoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                var ctx = await _listener.GetContextAsync().WaitAsync(ct);
                if (ctx.Request.Url?.AbsolutePath == "/metrics")
                {
                    ctx.Response.ContentType = "text/plain; version=0.0.4; charset=utf-8";
                    await Metrics.DefaultRegistry.CollectAndExportAsTextAsync(ctx.Response.OutputStream);
                }
                else if (ctx.Request.Url?.AbsolutePath == "/healthz")
                {
                    var buf = "ok"u8.ToArray();
                    ctx.Response.ContentType = "text/plain";
                    await ctx.Response.OutputStream.WriteAsync(buf, ct);
                }
                else
                {
                    ctx.Response.StatusCode = 404;
                }

                ctx.Response.Close();
            }
            catch (Exception) when (ct.IsCancellationRequested)
            {
                break;
            }
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "Metrics request failed");
            }
        }
    }

    public void Dispose()
    {
        _cts?.Cancel();
        if (_listener.IsListening)
        {
            _listener.Stop();
        }

        _listener.Close();
    }
}
