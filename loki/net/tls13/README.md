# tls13

A copy of `core:crypto/tls` of Odin (dev-2026-12-nightly, `709b1cf`; license in `LICENSE`), changed in two places, each marked with `LOKI:`

- `tls_client.odin`: a server may send `supported_groups` in its encrypted extensions. The original ends the connection with `Illegal_Parameter`.
- `tls_internal.odin`: an alert in place of the ServerHello was reported as `Unexpected_Message` instead of what it said.

When Odin has these, delete this folder and import `core:crypto/tls` again in `net.odin`, `stream.odin` and `tls.odin`.
