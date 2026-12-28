using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Serialization;

var mode = args[0];
var builder = WebApplication.CreateSlimBuilder();
builder.Logging.ClearProviders();
var app = builder.Build();
var port = 18481;
app.Use((HttpContext ctx, RequestDelegate next) =>
{
    ctx.Response.Headers.XContentTypeOptions = "nosniff";
    return next(ctx);
});
if (int.TryParse(mode, out var count))
{
    if (count == 0)
        app.MapGet("/payload/{size}", (int size) =>
            size is 1024 or 65536 or 1048576
                ? Results.Json(new Blob(new string('x', size - 11)), Wire.Default.Blob)
                : Results.NotFound());
    for (int i = 0; i < count; i++)
        app.MapGet($"/catalog/{i}", () => "ok");
}
else if (mode == "database")
{
    app.MapPost("/increment", () =>
    {
        var n = Db.increment();
        return n == 0 ? Results.StatusCode(500) : Results.Text(n.ToString());
    });
}
else if (mode == "business")
{
    port = 18520;
    var approvals = new Approvals();
    app.MapPost("/api/deals/{id}", (HttpContext ctx, string id) => approvals.Apply(ctx, id));
    app.MapPost("/v1/deals/{id}", (HttpContext ctx, string id) => approvals.Apply(ctx, id));
}
else
{
    port = 18485;
    if (mode is "logged" or "traced")
        app.Use(async (HttpContext ctx, RequestDelegate next) =>
        {
            var start = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() * 1000000;
            var tick = Stopwatch.GetTimestamp();
            var trace = ActivityTraceId.CreateRandom().ToString();
            var span = ActivitySpanId.CreateRandom().ToString();
            ctx.Response.Headers["X-Request-Id"] = span;
            await next(ctx);
            var duration = (long)Stopwatch.GetElapsedTime(tick).TotalNanoseconds;
            var status = ctx.Response.StatusCode;
            var access = new Access(start, duration, "GET", "/orders/{id}", status, trace, span);
            Console.Error.WriteLine(JsonSerializer.Serialize(access, Wire.Default.Access));
            if (mode == "traced")
                Telemetry.Emit(access);
        });
    app.MapGet("/orders/{id}", (string id, HttpContext ctx) =>
    {
        ctx.Response.Headers.CacheControl = "no-store";
        if (ctx.Request.Headers["x-demo-role"] != "member")
            return Results.Json(new Error("denied"), Wire.Default.Error, statusCode: 403);
        if (id != "42")
            return Results.Json(new Error("missing"), Wire.Default.Error, statusCode: 404);
        return Results.Json(new Order(42), Wire.Default.Order);
    });
}
app.Run($"http://127.0.0.1:{port}");

static class Db
{
    [DllImport("benchdb")]
    internal static extern ulong increment();
}

record Blob(string data);
record Order(int id);
record Error(string error);
record Access(long start_unix_ns, long duration_ns, string method, string route, int status, string trace_id, string span_id);
[JsonSerializable(typeof(Blob))]
[JsonSerializable(typeof(Order))]
[JsonSerializable(typeof(Error))]
[JsonSerializable(typeof(Access))]
partial class Wire : JsonSerializerContext { }
