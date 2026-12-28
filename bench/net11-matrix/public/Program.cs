using System.Globalization;
using System.Text.Json.Serialization;

var builder = WebApplication.CreateSlimBuilder();
builder.Logging.ClearProviders();
var app = builder.Build();
app.Use((HttpContext ctx, RequestDelegate next) =>
{
    ctx.Response.Headers.XContentTypeOptions = "nosniff";
    return next(ctx);
});
app.MapGet("/", () => "Hello, World!");
app.MapGet("/users/{id}", (string id) =>
    ulong.TryParse(id, NumberStyles.None, CultureInfo.InvariantCulture, out var key) && key == 42
        ? Results.Json(new User(key, "Ada"), Wire.Default.User)
        : Results.Json(new Error("missing"), Wire.Default.Error, statusCode: 404));
app.Run("http://127.0.0.1:18090");

record User(ulong id, string name);
record Error(string error);
[JsonSerializable(typeof(User))]
[JsonSerializable(typeof(Error))]
partial class Wire : JsonSerializerContext { }
