# DBD::Spanner

DBI database driver for Google Cloud Spanner backed by
`Google::Cloud::Spanner::V1::SpannerClient` (gRPC/HTTP2 and REST) with
support for the DBI 1.656+ non-blocking asynchronous execution interface.

## Features

- Standard DBI `connect`, `prepare`, `execute`, `fetchrow_arrayref`,
  `fetchrow_hashref`, `finish`, `disconnect`.
- Automatic Spanner session management via `create_session`.
- Non-blocking async execution (`Async => 1`) yielding `DBI_ASYNC_WOULDBLOCK`
  (`HYAS0`).
- HTTP/2 gRPC stream multiplexing (`AsyncMultiplex => 1` enabled by default).
- Event-loop integration via `AsyncWatcher` (`on_add` / `on_remove`),
  `_async_read_ready`, and `_async_write_ready`.
- Non-blocking row consumption via `fetch_async_row` and `fetch_async_hashref`.

## Testing

```bash
PERL5LIB=/path/to/dbi/blib/lib:/path/to/dbi/blib/arch prove -bv -Ilib t/
```
