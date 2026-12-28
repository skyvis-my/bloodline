using System.Text.Json;

// One simulated actor and resource. Only the benchmark contract is implemented.
sealed class Approvals
{
    readonly Dictionary<string, (string match, string body, long revision, long expires)> saved = new();
    long revision = 1;

    public async Task<IResult> Apply(HttpContext ctx, string id)
    {
        ctx.Response.Headers.CacheControl = "no-store";
        var headers = ctx.Request.Headers;
        if (headers["x-demo-role"] != "member" || id != "7")
            return Results.StatusCode(403);
        if (!ctx.Request.HasJsonContentType()) return Results.StatusCode(415);
        var match = headers.IfMatch.ToString();
        var key = headers["Idempotency-Key"].ToString();
        if (match.Length == 0) return Results.StatusCode(428);
        if (key.Length is 0 or > 128) return Results.StatusCode(422);
        using var reader = new StreamReader(ctx.Request.Body);
        var body = await reader.ReadToEndAsync();
        try
        {
            using var doc = JsonDocument.Parse(body);
            var root = doc.RootElement;
            if (!root.TryGetProperty("action", out var action) || action.GetString() != "approve" ||
                !root.TryGetProperty("data", out var data) || !data.TryGetProperty("note", out var note) ||
                string.IsNullOrWhiteSpace(note.GetString()) || note.GetString()!.Length > 128)
                return Results.StatusCode(422);
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException)
        {
            return Results.StatusCode(422);
        }
        lock (saved)
        {
            var now = Environment.TickCount64;
            if (saved.TryGetValue(key, out var old) && old.expires > now)
            {
                if (old.match != match || old.body != body) return Results.StatusCode(409);
                ctx.Response.Headers["Idempotent-Replayed"] = "true";
                return Reply(ctx, old.revision);
            }
            if (match != $"\"{revision}\"") return Results.StatusCode(412);
            if (saved.Count >= 512)
            {
                foreach (var entry in saved)
                    if (entry.Value.expires <= now) saved.Remove(entry.Key);
                if (saved.Count >= 512) return Results.StatusCode(503);
            }
            saved[key] = (match, body, ++revision, now + 60000);
            return Reply(ctx, revision);
        }
    }

    static IResult Reply(HttpContext ctx, long n)
    {
        ctx.Response.Headers.ETag = $"\"{n}\"";
        return Results.Text($"{{\"revision\":{n}}}", "application/json");
    }
}
