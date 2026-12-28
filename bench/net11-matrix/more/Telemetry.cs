static class Telemetry
{
    // All route and service fields are fixed test values.
    public static void Emit(Access a)
    {
        Console.WriteLine(
            "{\"resourceSpans\":[{\"resource\":{\"attributes\":[{\"key\":\"service.name\",\"value\":{\"stringValue\":\"dx\"}}]}," +
            "\"scopeSpans\":[{\"scope\":{\"name\":\"minimal.http\"},\"spans\":[{" +
            $"\"traceId\":\"{a.trace_id}\",\"spanId\":\"{a.span_id}\"," +
            "\"name\":\"GET /orders/{id}\",\"kind\":2,\"flags\":1," +
            $"\"startTimeUnixNano\":\"{a.start_unix_ns}\",\"endTimeUnixNano\":\"{a.start_unix_ns + a.duration_ns}\"," +
            "\"attributes\":[{\"key\":\"http.request.method\",\"value\":{\"stringValue\":\"GET\"}}," +
            "{\"key\":\"url.scheme\",\"value\":{\"stringValue\":\"http\"}}," +
            "{\"key\":\"http.route\",\"value\":{\"stringValue\":\"/orders/{id}\"}}," +
            "{\"key\":\"http.response.status_code\",\"value\":{\"intValue\":\"" + a.status +
            "\"}}],\"status\":{\"code\":0}}]}]}]}");
    }
}
