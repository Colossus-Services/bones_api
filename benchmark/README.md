# Benchmarks

In-process benchmarks for the framework's own overhead — no socket, no HTTP
client, and (for the DB suite) an in-memory adapter, so what is measured is
`bones_api` itself rather than I/O.

| Suite | Covers |
|---|---|
| `bones_api_benchmark.dart` | The request path: `APIRequest`, routing, `APIRoot.call` |
| `json_benchmark.dart` | JSON request/response encoding and decoding |
| `db_benchmark.dart` | The DB entity path against `DBSQLMemoryAdapter` |

```bash
dart run benchmark/bones_api_benchmark.dart
dart run benchmark/json_benchmark.dart
dart run benchmark/db_benchmark.dart
```

For an end-to-end benchmark of a whole application against a real database
(memory, SQLite or PostgreSQL), with recorded results, see the
[`db_users/`](db_users/README.md) sub-project.

To compare a change, record a baseline on your machine first — throughput is
hardware- and load-specific, so numbers are only meaningful relative to a run
on the same machine:

```bash
# 1. before the change
dart run benchmark/bones_api_benchmark.dart --emit-baseline

# 2. paste the emitted map into `_baseline` in bones_api_benchmark.dart

# 3. after the change
dart run benchmark/bones_api_benchmark.dart
```

The report then gains a `VS BASE` column.

## Reading the results

The suite is deliberately layered, so a regression can be attributed instead of
just observed at the top:

| Layer | What it isolates |
|---|---|
| `APIRequest.get: *` | Path splitting, parameters, `requestedUri` |
| `APIRequest.pathParts` / `pathPart(0)` | Path accessors used on every dispatch |
| `APIRoot.getModuleByRequest`, `APIModule.getRouteHandlerByRequest` | Routing table lookups |
| `APIResponse.ok(String)` | Response construction |
| `APIRouteHandler.call (direct)` | A route call without the module/root layers |
| `APIModule.call (direct)` | Adds module resolution and security checks |
| `APIRoot.call: *` | Full dispatch, including the per-call `Zone` |
| `APIRoot.call: ping [server request*]` | As `APIServer` builds a request (`originalRequest`): adds the check of its query string for sensitive parameters; `pending entity param` a route parameter of an entity type with no handler |

`db_benchmark.dart` also measures the checks of encrypted fields
(`EntityField.encrypted()`, 1.40.0+) that every query, store and log line
takes, for entities without encrypted fields too:

| Benchmark | What it isolates |
|---|---|
| `DBAdapter.isEncryptedField (*)` | The check of each field condition the SQL encoder encodes: a table with a repository, and one with none (a miss) |
| `DBRepositoryAdapter.fieldsEncryption [*]` | The encryption of a repository's entity, with its fields known or not (a `GenericEntityHandler` that has seen no entity) |
| `EntityHandler.describeEntity [*]` | An entity described for a log line (masked if it has encrypted fields): its handler knowing all, or a referenced entity's fields unknown (masked) |
| `repository.count (empty table) [fields unknown]` | A query of a repository whose handler doesn't know its fields |
| `repository.selectByID` / `store (update)` `[encrypted field]` | The cost of an encrypted field itself (AES-GCM), vs `[plain]` |

Each pair should cost about the same, except the last (the encryption
itself). 1.41.2 made them so (Apple M5): `isEncryptedField (no
repository)` 2.4 us → 0.014 us, `fieldsEncryption [fields unknown]`
1.2 us → 0.008 us, `pending entity param` 0.84 us → 0.77 us. Their timing
guards are in `test/bones_api_hot_path_benchmark_test.dart` (tag
`benchmark`, skipped by default), and `test/bones_api_hot_path_test.dart`
guards them by counting their work.

Each `APIRoot.call` benchmark builds a fresh `APIRequest`, so subtract the
matching `APIRequest.get` cost to isolate the dispatch itself.

## Note on route logging

`APIRouteConfig.log` defaults to `true`, and the `CALL>` / `RESPONSE>` records
it emits are a large share of the cost of an otherwise trivial route. The suite
measures both, as `APIRoot.call: ping (empty payload)` and
`APIRoot.call: ping [route log off]`, so the trade-off stays visible.

Disable it per route when throughput matters more than the audit trail:

```dart
routes.get('ping', handler, config: const APIRouteConfig(log: false));
```

## Where the DB and JSON time goes

Recorded once on one machine, as orders of magnitude rather than targets.

**JSON** is in reasonable shape. `Json.encodeToSink` — the response path — runs
close to a bare `dart:convert` encode of the same value (~1.5us vs ~1.2us for a
small map), and is *faster* for larger payloads because it writes bytes to a
sink instead of building a `String`. Request bodies are parsed with
`dart:convert` directly, so there is no `bones_api` layer to remove there.

**DB**, per `db_benchmark.dart` (50 rows):

| | us/op |
|---|---|
| `ConditionParseCache.parseQuery` (cached) | 0.009 |
| `Entity.toJson` | 0.074 |
| `generateSelectSQL` | 0.81 |
| `EntityHandler.createFromMap` | 1.11 |
| `ConditionParser.parse` (shared parser) | 2.67 |
| `Transaction.executeBlock` (empty) | 2.40 |
| `repository.selectByID` | 7.2 |
| `repository.selectByQuery` | 20.4 |

The two things a query is *assumed* to be expensive for are not: query parsing
is cached (~300x cheaper than parsing), and SQL generation is under a
microsecond.

**Read `selectByQuery` with the row count in mind.** `DBSQLMemoryAdapter`
answers a non-ID condition by scanning the table `Map` and evaluating the
condition per row, so that number is mostly the scan, not framework overhead.
Use `--rows=N` to separate the two:

```bash
dart run benchmark/db_benchmark.dart --rows=400
```

| rows | `selectByQuery` |
|---|---|
| 10 | 10.9us |
| 50 | 20.4us |
| 400 | 105.9us |

Linear: roughly 8.5us fixed plus ~0.24us per row. Only the fixed part is
framework cost shared with a real SQL adapter, where the database does the
filtering — so do not read 20us as "the cost of a query" in production.

Of that fixed part, an empty `Transaction.executeBlock` is ~2.3us. That is the
floor under every DB operation, and the largest remaining fixed cost.

### What the transaction floor is *not*

Measured and ruled out, so this does not have to be repeated:

| | us/op |
|---|---|
| `Transaction()` constructor | 0.068 |
| `Zone.current.fork()` | 0.032 |
| `asyncTry` (sync block, `onError` + `onFinally`) | 0.030 |
| `Completer()` | 0.011 |
| commit logging (`root=INFO` vs `OFF`) | ~0.23 |
| **`Transaction.executeBlock` (empty)** | **2.3** |

A nested `executeBlock` adds only ~0.04us, since it short-circuits to the
enclosing transaction — that path is already optimal.

None of the named pieces accounts for the total. What is left is the async
plumbing itself: the commit path threads through several `resolveMapped` hops,
completers and zone-field reads, and an `await` of an already-completed value
costs ~0.15us on its own. Cutting it means restructuring the synchronous path
so it stops allocating futures, which is a real refactor of core transaction
code rather than an incremental fix — worth doing deliberately, with a
profiler, not opportunistically.

Note `ConditionParser` builds its PetitParser grammar lazily on first use
(~125us). `bones_api` holds it in a `static final`, so this is a one-off
startup cost — but constructing a `ConditionParser` per query would not be.
