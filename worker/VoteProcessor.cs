using System.Text.Json;
using System.Text.Json.Serialization;
using Npgsql;
using Prometheus;
using StackExchange.Redis;

namespace Voting.Worker;

public sealed class VoteProcessor : BackgroundService
{
    private static readonly Counter Processed = Metrics.CreateCounter(
        "worker_votes_processed_total",
        "Votes written to PostgreSQL",
        "option");

    private static readonly Counter Errors = Metrics.CreateCounter(
        "worker_errors_total",
        "Worker processing errors");

    private readonly ILogger<VoteProcessor> _logger;
    private readonly string _redisHost;
    private readonly int _redisPort;
    private readonly string? _redisPassword;
    private readonly string _pgConn;
    private readonly int _pollMs;

    public VoteProcessor(ILogger<VoteProcessor> logger)
    {
        _logger = logger;
        _redisHost = Environment.GetEnvironmentVariable("REDIS_HOST") ?? "redis";
        _redisPort = int.Parse(Environment.GetEnvironmentVariable("REDIS_PORT") ?? "6379");
        _redisPassword = Environment.GetEnvironmentVariable("REDIS_PASSWORD");
        if (string.IsNullOrWhiteSpace(_redisPassword))
        {
            _redisPassword = null;
        }

        var host = Environment.GetEnvironmentVariable("POSTGRES_HOST") ?? "db";
        var port = Environment.GetEnvironmentVariable("POSTGRES_PORT") ?? "5432";
        var db = Environment.GetEnvironmentVariable("POSTGRES_DB") ?? "votes";
        var user = Environment.GetEnvironmentVariable("POSTGRES_USER") ?? "postgres";
        var pass = Environment.GetEnvironmentVariable("POSTGRES_PASSWORD") ?? "postgres";
        _pgConn = $"Host={host};Port={port};Database={db};Username={user};Password={pass}";
        _pollMs = int.Parse(Environment.GetEnvironmentVariable("WORKER_POLL_MS") ?? "100");
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await EnsureSchemaAsync(stoppingToken);

        var options = new ConfigurationOptions
        {
            EndPoints = { { _redisHost, _redisPort } },
            Password = _redisPassword,
            AbortOnConnectFail = false,
        };

        await using var redis = await ConnectionMultiplexer.ConnectAsync(options);
        var db = redis.GetDatabase();

        // Prime Prometheus series so Grafana panels are never empty
        Processed.WithLabels("a");
        Processed.WithLabels("b");
        Errors.IncTo(0);

        _logger.LogInformation("Worker listening on Redis queue 'votes'");

        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                var value = await db.ListLeftPopAsync("votes");
                if (value.IsNullOrEmpty)
                {
                    await Task.Delay(_pollMs, stoppingToken);
                    continue;
                }

                var payload = JsonSerializer.Deserialize<VoteMessage>(value!);
                if (payload is null || string.IsNullOrWhiteSpace(payload.VoterId) ||
                    (payload.Vote != "a" && payload.Vote != "b"))
                {
                    _logger.LogWarning("Skipping invalid payload: {Payload}", value.ToString());
                    continue;
                }

                await InsertVoteAsync(payload, stoppingToken);
                Processed.WithLabels(payload.Vote).Inc();
                _logger.LogInformation("Persisted vote {Vote} for {Voter}", payload.Vote, payload.VoterId);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                break;
            }
            catch (Exception ex)
            {
                Errors.Inc();
                _logger.LogError(ex, "Failed processing vote");
                await Task.Delay(500, stoppingToken);
            }
        }
    }

    private async Task EnsureSchemaAsync(CancellationToken ct)
    {
        for (var attempt = 1; attempt <= 30; attempt++)
        {
            try
            {
                await using var conn = new NpgsqlConnection(_pgConn);
                await conn.OpenAsync(ct);
                await using var cmd = new NpgsqlCommand(
                    """
                    CREATE TABLE IF NOT EXISTS votes (
                      id VARCHAR(255) PRIMARY KEY NOT NULL,
                      vote VARCHAR(8) NOT NULL,
                      created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
                      updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                    );
                    """,
                    conn);
                await cmd.ExecuteNonQueryAsync(ct);
                _logger.LogInformation("PostgreSQL schema ready");
                return;
            }
            catch (Exception ex) when (attempt < 30)
            {
                _logger.LogWarning(ex, "Waiting for PostgreSQL (attempt {Attempt})", attempt);
                await Task.Delay(TimeSpan.FromSeconds(2), ct);
            }
        }

        throw new InvalidOperationException("Could not initialize PostgreSQL schema");
    }

    private async Task InsertVoteAsync(VoteMessage vote, CancellationToken ct)
    {
        // Each cast is a new row so Results + Grafana totals move on every click
        // (voter_id is only used for tracing, not as the primary key).
        await using var conn = new NpgsqlConnection(_pgConn);
        await conn.OpenAsync(ct);
        await using var cmd = new NpgsqlCommand(
            """
            INSERT INTO votes (id, vote) VALUES (@id, @vote);
            """,
            conn);
        cmd.Parameters.AddWithValue("id", Guid.NewGuid().ToString("N"));
        cmd.Parameters.AddWithValue("vote", vote.Vote);
        await cmd.ExecuteNonQueryAsync(ct);
    }

    private sealed class VoteMessage
    {
        [JsonPropertyName("voter_id")]
        public string VoterId { get; set; } = "";

        [JsonPropertyName("vote")]
        public string Vote { get; set; } = "";
    }
}
