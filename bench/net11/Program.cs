using System.Globalization;

var builder = WebApplication.CreateBuilder();
builder.Logging.ClearProviders();
var app = builder.Build();
var orders = args.Contains("orders");

app.Use(async (context, next) =>
{
    if (orders) context.Response.Headers.CacheControl = "no-store";
    context.Response.Headers.XContentTypeOptions = "nosniff";
    await next(context);
});

if (orders)
{
    app.MapGet("/orders/{id}", (string id, HttpRequest request) =>
    {
        if (request.Headers["x-demo-role"] != "member")
            return Results.Json(new { error = "denied" }, statusCode: 403);
        if (id != "42")
            return Results.Json(new { error = "missing" }, statusCode: 404);
        return Results.Json(new { id = 42 });
    });
}
else
{
    app.MapGet("/", () => "Hello, World!");
    app.MapGet("/users/{id}", (string id) =>
        ulong.TryParse(id, NumberStyles.None, CultureInfo.InvariantCulture, out var key) && key == 42
            ? Results.Json(new { id = key, name = "Ada" })
            : Results.Json(new { error = "missing" }, statusCode: 404));
}

app.Run(orders ? "http://127.0.0.1:18485" : "http://127.0.0.1:18090");
