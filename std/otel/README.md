# `std:otel`

Small, opt-in OpenTelemetry tracing with OTLP/HTTP JSON export.

```loki
import "std:otel/otel";

otel.configure(otel.from_env("My App"));
otel.Tracer tr = otel.tracer("My App");
otel.Span work = tr.start("region.build");
work.set_string("region.name", "Zugspitze");
work.set_int("region.chunks", 4);
tr.end(work, otel.Status.Ok);
otel.flush();
```

## Counters

```loki
otel.Counter requests = otel.counter("http.requests", {"method": "GET"});
requests.add();
requests.add(3);

otel.counter_add("region.chunks", 4, {"kind": "heights"});
otel.metrics_flush();
```

Counter values are monotonic and cumulative for each name-and-attribute set.

## Logs

```loki
otel.write_log("Region build started", otel.LogSeverity.Info, {"region": "Zugspitze"});

otel.Span work = tr.start("region.build");
otel.write_log_span(work, "Heights completed", otel.LogSeverity.Info);
tr.end(work, otel.Status.Ok);

otel.logs_flush();
```

Logs support OTLP severity text and number, primitive attributes, and optional
trace/span correlation.

## Configuration

`otel.configure(otel.Config cfg)` starts the exporter worker. `otel.from_env(...)`
reads the standard OTLP environment variables:

- `OTEL_EXPORTER_OTLP_ENDPOINT`
- `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT`
- `OTEL_EXPORTER_OTLP_HEADERS`
- `OTEL_RESOURCE_ATTRIBUTES`
- `OTEL_SERVICE_NAME`
- `OTEL_SDK_DISABLED`
- `OTEL_CONSOLE_EXPORTER`
- `OTEL_TRACES_EXPORTER=console`
- `OTEL_METRICS_EXPORTER=console`
- `OTEL_LOGS_EXPORTER=console`

The default endpoint is `http://localhost:4318/v1/traces`.

Set `console_export = true` on `otel.Config` to print every batched OTLP
payload to the local console as an additional exporter. Console output can be
used alone or together with OTLP HTTP export:

```loki
otel.Config cfg = otel.from_env("My App");
cfg.console_export = true;
otel.configure(cfg);
```

`OTEL_EXPORTER_OTLP_HEADERS` and `OTEL_RESOURCE_ATTRIBUTES` use comma-separated
`key=value` pairs.

## Trace context

```loki
otel.TraceContext parent = otel.context(work);
otel.Span child = tr.start_child("builder.heights", parent);
tr.end(child, otel.Status.Error, "height source failed");
```

Pass `TraceContext` values to functions or `MessageQueue` workers. Each trace
uses a UUID v7-derived 32-character trace ID, and each span uses a
16-character span ID.

## Export

Completed spans are batched and posted asynchronously in OTLP/HTTP JSON.
Export failures are caught and do not stop the caller. Use `otel.flush()` before
a shutdown or call `otel.shutdown()` to flush and stop the exporter worker.
