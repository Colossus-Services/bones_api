## 1.44.0

**Sensitive values kept out of URLs.** An `APIModuleProxy` client sent a call
with only primitive values by `GET`, also the `@APISensitive()` ones: a URL is
kept in access logs (servers, proxies, load balancers). Regenerate the proxies
to get it (`dart run build_runner build`).

- `APIModuleProxyHttpCaller`: a call to a route with an `@APISensitive()`
  parameter is sent by `POST`, with the parameters in the JSON body.
  - The proxies forward `APISensitive` (`ClassProxy.forwardAnnotations`), see
    `APIModuleProxyCallerListener.isSensitiveCall`.
  - **Breaking for custom callers**: `onCall`, `doRequest` and a
    `requestHandler` have a new optional parameter, to be added to an override
    or a handler: `{ClassProxyMethodInfo? methodInfo}`.
  - Such a route must accept `POST` (not registered with `routes.getFrom`):
    otherwise the call throws.
  - Only `@APISensitive()` reaches the proxies, not an `APIRouteConfig` in the
    method (`sensitiveParameters`, `sensitive`).
- `@APISensitive()` can also mark a route's method: the whole route is
  sensitive, with all its parameters.
  - `APIRouteConfig.sensitive`, for a route added without reflection.
  - `APIRouteHandler.isSensitive` and `isSensitiveParameter`; `sensitive` in
    `API-INFO`.
- `APIModuleProxyHttpCaller.maxGetURLLength` (`defaultMaxGetURLLength`: 2000):
  a call whose `GET` URL would be longer is sent by `POST`, since servers and
  proxies can refuse it (and again by `GET` if the route only accepts it).
  `null` for no limit.
- `APIModuleProxyCallerResponseError`: an app can log or report it without the
  secrets of the call.
  - `parameters`: the sensitive ones are masked as `<sensitive>`
    (`@APISensitive()`, or a name as `password`, also inside a `Map` or a
    `List`: `APIRequest.isSensitiveName`).
  - `toString`: only the parameters' names in the URL.
- `APIRoot.refuseSensitiveQueryParameters`: with the config
  `refuse_sensitive_query_parameters: true` (default: `false`), a request with
  a sensitive parameter in the URL query string is refused (`400`), instead of
  only logging a warning. Also a password or a token in the URL of the
  authentication route.
- reflection_factory: ^2.16.0 (generated code rebuilt)
- mysql1: ^0.23.0: a `DECIMAL` is read as its exact value, not as a `double`
  (`12345678901234567.89` lost its cents), without the zeros that only fill
  the column's scale.
- postgres: ^3.8.0
- sqlite3: ^3.9.4
- mercury_client: ^2.5.0
- petitparser: ^7.3.0
- shelf_static: ^1.2.1
- project_template: ^1.1.3
- test: ^1.34.0

## 1.43.0

- `APITestConfigDockerPostgreSQL` and `APITestConfigDockerMySQL`: `shared`
  (default `false`): the test files of a `dart test` run (one process) share
  one database container, each with a database of its own, instead of each
  starting a container.
  - The container is identified by the run's `pid` and the configuration
    (image, user, password, settings...): the first `start` starts it (exactly
    one, even when files start at the same moment), the others attach to it.
    It's removed when the `dart test` process exits, even if killed.
  - Each `start` creates a database with a unique name (`sharedDatabaseName`:
    prefix, `pid`, a per-isolate token and a counter) and points the config
    at it (`database`, and the port chosen by Docker). `stop` drops it
    (closing its connections) and releases the container without stopping
    it.
  - `ephemeral` is on, and the connection limit is raised
    (`max_connections`: `sharedMaxConnections`, 500 for PostgreSQL, 1000 for
    MySQL) unless set. `cleanContainer`, `containerNamePrefix` (except as the
    database name prefix) and `dockerChosenPort` don't apply.
  - `runSQL`, `createTableSQL` and `listTables` work on the config's database.
  - Every config follows the same container's output: it isn't logged on
    each start (only when the container isn't ready, or its database can't
    be created), and each config keeps at most
    `APITestConfigDockerDB.sharedOutputLimit` (200) lines of STDOUT/STDERR.
  - `APITestConfigDockerPostgreSQL.logStatement` is ignored (each config
    would receive the statements of every test file); `log_statement` in
    `settings` still applies.
  - `APITestConfigDockerPostgreSQL` requires PostgreSQL 13+
    (`sharedMinimumVersion`): `stop` drops the config's database with
    `DROP DATABASE ... WITH (FORCE)`. A numeric `version` below 13 (e.g.
    `12`, `12.4`, `12-alpine`) throws an `ArgumentError` at construction;
    `latest` and other non-numeric tags are accepted. `parseMajorVersion`
    gives a tag's major version.
  - `APITestConfigDockerDB`: `shared`, `processId`, `containerRunOptions`,
    `newSharedDatabaseName`, `sharedDatabaseName`, `createSharedDatabase`,
    `dropSharedDatabase`, `labelSharedProcess` and `sharedOutputLimit`.
- `APITestConfigDockerMySQL.listTables`: drops the `Tables_in_<database>`
  header of any database (was only `mydb`).
- Tests: the PostgreSQL test files run with `shared` when
  `BONES_API_TEST_SHARED_DB=true`; `bones_api_test_utils_shared_test.dart`
  runs two test files in one `dart test` run and checks they share one
  container per database type, each with its own tables, and that it's
  removed when the run ends.
- docker_commander: ^3.2.0
- reflection_factory: ^2.14.1 (generated code rebuilt). It resolves the
  types of fields inherited with a type argument (`List<T>` of
  `extends Counted<int>` is `List<int>`, was `List<dynamic>`), so such
  classes now take `instantiateFromMapImpl`'s direct call (test updated).

## 1.42.3

**Fix (regression in 1.42.1 and 1.42.2):** `entityRepositoriesBuildOrder` returned
the repositories in their registration order instead of the hierarchical
order (a table after the tables it references). An app that registers a
repository before the ones it references could then miss relationship rows
in its selects (e.g. `user.addresses =~ [?]` returning nothing), with access
checks built on them passing wrongly. Upgrade from 1.42.1 and 1.42.2.

- `SQLBuilderIterableMapEntryExtension.toHierarchicalOrder` / `bestOrder`:
  iterate their input once. Given a lazy `Iterable` that creates the
  `CreateTableSQL`s on each iteration (`entityRepositories.map(...)` in
  `generateEntityRepositoresCreateTableSQLs`), the second iteration created
  other instances than the ordered ones: every `indexOf` was `-1`, and the
  entries kept their input order. Until 1.42.0, `entityRepositoriesBuildOrder`
  ordered that map again (over a concrete map), which hid it; 1.42.1 removed
  that second ordering.
- Tests: both methods over a lazy `Iterable` (ordered, iterated once), and
  `entityRepositoriesBuildOrder` with a dependent repository registered first.

## 1.42.2

- `graph_explorer: ^1.2.1` (was `^1.2.0`): requires the faster walk that
  orders the tables at boot (`walkOutputsOrderFrom` ~1.3s → ~50ms on a
  188-table schema, same order), so an app upgrading bones_api also gets it.

## 1.42.1

Faster boot on a DB with many tables:

- `DBSQLAdapter.entityRepositoriesBuildOrder`: no longer orders the tables a
  second time. `generateEntityRepositoresCreateTableSQLs` already returns
  them in `toHierarchicalOrder`, and ordering them again gives the same
  order (it sorts by name first), at the cost of a whole graph walk: ~1.3s
  of a 188-table schema's boot (more on a slower server CPU).
- The rest of the ordering time was in `graph_explorer`'s walk
  (`walkOutputsOrderFrom`), ~1.3s → ~50ms in `graph_explorer` 1.2.1 (same
  order), picked up by the `^1.2.0` constraint once published.
- Test: `toHierarchicalOrder` is deterministic, the same order whatever the
  input order (new instances, shuffled).

## 1.42.0

Ordering by a field: the `select*` methods (and `paginate*`) take
`orderBy`, a field name, on every adapter. Until now the only order was the
ID (`orderByID`), so a select sorted by anything else (most recent first)
had to load every row and sort in Dart.

- `orderBy` (`EntitySource`, `EntityRepository`, `APIRepository`,
  `IterableEntityRepository`, `DBEntityRepository`,
  `DBRelationalEntityRepository`, and the adapters' `doSelect*`):
  - Orders by the field, then by the ID (the tiebreaker that keeps pages
    stable), both in `orderDirection`. It always orders (`orderByID` is
    irrelevant with it), and works with `limit`, `offset` and `page`.
  - `NULL` is the largest value (last ascending, first descending) on every
    adapter: PostgreSQL's own order.
  - The field is resolved by `EntityHandler.resolveOrderByField` (its name or
    its column's: `createdAt` / `created_at`), and must be a scalar (number,
    string, date, enum, bool). An unknown field, a reference to another
    entity or a collection throws an `ArgumentError`, and so does an
    encrypted field (`EntityField.encrypted()`) on every adapter
    (`DBEntityRepository.resolveSelectOrderBy`).
  - Strings follow each engine's collation: in memory, in the object
    adapters and in SQLite (`BINARY`) by code unit (`'B' < 'a'`); in
    PostgreSQL and MySQL by the column's collation (MySQL's default `_ci`
    ignores case). An enum is ordered by its name: a MySQL `ENUM` column
    orders by its declared values, which bones_api declares sorted.
- SQL: `ORDER BY <column>, <id>` (`SQL.orderByColumn`,
  `SQLDialect.orderByFieldSQL`). How `NULL` is made the largest value is per
  dialect (`SQLDialect.nullsOrdering`, `SQLNullsOrdering`):
  - PostgreSQL: the plain column (`native`), so an index can serve the
    order.
  - SQLite: `NULLS LAST` / `NULLS FIRST` (`nullsKeyword`).
  - MySQL (and the default): `col IS NULL, col` (`isNullExpression`).
  - Through a to-many relationship's subquery, the order is on the main
    table's column, as the ID order.
- In memory (`DBSQLMemoryAdapter`, the `DBObjectAdapter`s,
  `IterableEntityRepository`): `applySelectOrderAndPagination` takes an
  `orderByGetter`, and `compareFieldValues` compares as the SQL engines do
  (an enum by name, `false` before `true`, numbers of different types by
  value). `toOrderFieldValue` parses a stored `DateTime` or number `String`
  (`DBSQLMemoryAdapter`'s SQL values, the object adapters' JSON) back by the
  field's type before comparing it: `-2 < 9.5 < 10`, not as text.
- `APIDBModule`: the `ORDER_BY=<field>` directive (kept in the pagination
  links; an invalid one is an error response).
- **Subclasses outside the package**: the overrides of these methods must
  add the optional `String? orderBy` parameter to compile:
  `EntitySource`/`EntityRepository` `select`, `selectIDsBy`, `selectAll`
  (also of `IterableEntityRepository`); `DBAdapter` `doSelectByIDs`,
  `doSelectAll`; `DBRelationalAdapter` `doSelect`, `doSelectIDsBy`;
  `DBSQLAdapter` `generateSelectSQL`, `generateSelectIDsSQL`. A custom
  adapter that orders rows in Dart from `SQL.orderByID` must also honor
  `SQL.orderByColumn`.
- Tests: the SQL of each dialect, `compareFieldValues`, the ordering by a
  `Decimal`, an enum and a bool with every pagination form, the snake_case
  column, the to-many `JOIN`, and the refused fields, on memory, SQLite,
  PostgreSQL and MySQL (`bones_api_entity_db_tests_base`); a `Decimal` by
  value on `DBSQLMemoryAdapter` and the object adapters; an encrypted field
  refused on every adapter (`bones_api_entity_field_encryption_tests_base`).

## 1.41.2

The hot paths of 1.40.0 (encrypted fields) and 1.41.0 (sensitive
parameters): each check now costs a lookup, not a search, an exception or a
re-check per call. A benchmark of a whole application (`db_users`) measured
1.41.1 within noise of 1.39.1: these were the cases it doesn't exercise.

- `DBAdapter.isEncryptedField` (called for each field condition the SQL
  encoder encodes): the repository of a table is cached, also a miss
  (invalidated by `EntityRepositoryProvider.registryGeneration`: a
  repository registered or closed, a provider or adapter known or closed). A table
  with no repository searched every known provider at each call: 2.4 us →
  0.014 us; a local table 0.031 us → 0.011 us.
- `DBRepositoryAdapter.fieldsEncryption` (every query, store and load),
  while a `GenericEntityHandler` has seen no entity: no `StateError` thrown
  and caught, nor a `createDefault` instance, at each call: 1.2 us →
  0.008 us.
  - `EntityHandler.knowsFields`, `encryptedFieldsIfKnown` and
    `hasEncryptedFieldsDeepIfKnown`: never throw (`null` while unknown).
    A handler whose inspection of an entity failed partway (e.g. a field
    with no type) doesn't know its fields.
  - A `GenericEntityHandler` tries to learn its fields from a
    `createDefault` instance once, not at each check.
- `EntityHandler.describeEntity` (the entities in the logs, e.g. each
  commit log): a handler that doesn't know its fields yet learns them from
  the entity described. Before, such an entity was always masked
  (`Type#id`), with no encrypted field too. It never throws (it's used by
  error handlers): an entity that can't be inspected is masked.
- `EntityHandler.hasEncryptedFieldsDeep`: a referenced entity whose fields
  aren't known yet no longer caches `true` forever (it may have encrypted
  fields, so still `true`, but checked again until known). While unknown,
  the references aren't traversed again until a handler is registered or
  learns its fields (`EntityHandlerProvider.registryGeneration`).
- `APIRouteHandler.sensitiveParameters` (an `APIServer` request reads it at
  each call): a parameter of an entity type with no handler registered is
  checked again only once a handler is registered
  (`EntityHandlerProvider.registryGeneration`), not at each call (a copy and
  a lookup per call, forever for a type that never gets one).
- Tests: `bones_api_hot_path_test` guards each of these paths by counting
  its work as the calls repeat (instantiators, lookups, re-checks), and
  their behavior; `bones_api_hot_path_benchmark_test` (tag `benchmark`,
  skipped by default) their timings, as ratios.
- Benchmarks: `db_benchmark` and `bones_api_benchmark` measure these paths,
  and the cost of an encrypted field itself (AES-GCM: `selectByID` ~32 us
  vs ~5 us, an update ~43 us vs ~8 us). `db_users`: 1.41.1 vs 1.39.1 in
  `HISTORY.md`.

## 1.41.1

- `APIServer`: a `500` response's body has the error's stack trace only in
  development (`APIServer.sendsStackTraces`: its `APIRoot`'s
  `APIConfig.development`). Otherwise only the error's message: the stack
  trace stays in the server's log (`SEVERE`). Before, it was always sent to
  the client, exposing the server's code and paths.
  - Also a request failing before its `APIRequest` is built (`ERROR
    processing request`).
  - An error that's a JSON value (e.g. a `Map`) stays decodable by the
    client (before, its stack trace was appended to it).
- `APIModule.call`: a route that throws is an `APIResponse.error` with only
  `ERROR: <error>` as its error (before, `ERROR: <error>\n<stack trace>`):
  its stack trace is in its `stackTrace` (and the log). Same for a failing
  `Future` payload.
- `APIDBModule`: its HTML pages show an error's stack trace only in
  development (a page reached with `onlyOnDevelopment: false`).

## 1.41.0

A minor version: sensitive route parameters (`@APISensitive()`), and no
secret in the requests' logs (`APIRequest.toString`).

- `APIRequest.toString`: safe by default (every log of a request).
  - Only the parameters' names, unless `withParameterValues` (the route
    error log asks for them only in development): then the sensitive ones
    are masked as `<sensitive>` (`APIRequest.isSensitiveParameter`).
  - The sensitive headers' values are masked (`APIRequest.isSensitiveName`):
    `Authorization: Bearer <masked>` (its scheme kept),
    `Cookie: <masked: session, theme>` (the cookies' names kept),
    otherwise `<masked>`.
  - Before, the route error log printed the parameters' values, and the
    uncaught asynchronous error log also the headers (`Authorization`,
    `Cookie`).
- `APIRequest.isSensitiveName`: a header or parameter name that contains
  `token`, `secret`, `password`, `passwd`, `key`, `auth`, `session`,
  `signature` or `credential` (`APIRequest.sensitiveNameParts`; also
  `x-apitoken`, `access_token`), or is in `APIRequest.sensitiveNames`
  (`cookie`, `set-cookie`, `pin`, `cvv`, `cvc`; an app can add its own), or
  a standard masked JSON field (`Json.standardJsonMaskField`).
- `APIRequest.maskHeaders` and `APIRequest.uriToLogString` (a URL with only
  its query parameters' names): also used by the `APIServer`'s error log
  and `500` body of a request that fails before its `APIRequest` is built
  (before, with its raw headers and URL), by `APIResponse.toInfos` (e.g.
  `Set-Cookie`) and the development response delay log.
- `APIServer`: an invalid JSON body's log preview has its sensitive members'
  values masked (e.g. `"password": "<sensitive>"`).
- `@APISensitive()`: marks a route method's parameter as sensitive (its
  value never logged). The module's reflection must be regenerated.
- `APIRouteConfig.sensitiveParameters`: the sensitive parameters of a route
  added without reflection.
- `APIRouteHandler.sensitiveParameters`: the route's sensitive parameters:
  `@APISensitive()`, configured, and a parameter of an entity with
  encrypted fields (`EntityHandler.hasEncryptedFieldsDeep`; an entity whose
  handler isn't registered yet is checked again at each use).
- A sensitive parameter received in the URL query string of an HTTP request
  logs a warning (once per route and parameter, never with the value): a
  URL is kept in access logs (servers, proxies, load balancers).
- `API-INFO`: a route's `sensitiveParameters` (`APIRouteInfo`).

## 1.40.0

A minor version: encrypted entity fields (`EntityField.encrypted()`), stored
encrypted with AES-256-GCM.

- `EntityField.encrypted()`: a `String` field encrypted when stored by a
  `DBEntityRepository` and decrypted when loaded. The entity, and so the app,
  always has the plain value. It works with every adapter: SQL (PostgreSQL,
  MySQL, SQLite, `DBSQLMemoryAdapter`) and object (memory, directory, GCS).
  - `null` and empty values are stored as they are. Any other value is
    encrypted, also a plain value starting with `enc:` and one already
    encrypted (stored as an opaque value): a client can't submit another
    row's encrypted value as its own secret. A restore
    (`EntityRepositoryProvider.populateFromSource`, e.g. of a dump) first
    decrypts the values encrypted for their field
    (`EntityRepository.decryptRestoredEntries`), so they're stored encrypted
    once.
  - An update of a loaded entity only stores (and encrypts) its changed
    fields: an unchanged encrypted value is not encrypted again.
  - Without a cipher, storing it fails (`EntityFieldCipherException`), unless
    `EntityFieldCipher.allowPlainStorage` (set by `APIRoot` only in
    development).
  - It can't be `unique` or `indexed`: each encryption of a value is
    different (a random nonce).
  - A query condition on it, also through a reference (`card.secret`), can
    only test `null` or `''` (never encrypted, stored as is), with `==`,
    `!=`, `=~` or `!~` (e.g. `secret != null`). Any other condition throws an
    `EncryptedFieldConditionError` (a `ConditionEncodingError`), without the
    condition's value; the repositories don't log its condition or
    parameters either, nor does its transaction
    (`TransactionOperation.redactMatcher`).
  - Logs and errors never show its plain value: an entity with encrypted
    fields, or referencing one that has them
    (`EntityHandler.hasEncryptedFieldsDeep`), is described as `Type#id`
    (`EntityHandler.describeEntity`) instead of its `toString` (often its
    JSON): in the transactions' logs of their results (`Committed> ...
    result:`), the repositories' error logs, the `TransactionOperation`s'
    `toString` (in the `DBAdapterException`s) and a sub-entity's
    `EntityFieldInvalid.message`.
  - An invalid value (e.g. over its `maximum`) is masked in its
    `EntityFieldInvalid` (`EntityField.encryptedValueMask`): its message is
    logged.
  - Its column's size fits the encrypted value: `VARCHAR` of
    `EntityFieldCipherAESGCM.encryptedLength(maximum)`. MySQL: a
    `VARCHAR(...) CHARACTER SET ascii` of its `maximum` or preferred size (up
    to 2048), refused over 16383. An existing column is not resized: widen it
    before encrypting its values.
  - A `GenericEntityHandler` of an entity with encrypted fields needs a
    `sampleEntity`: its fields must be known to decrypt the first load.
  - Decrypting doesn't hide the value from responses: an API response still
    needs access rules (`EntityAccessRules.blockFields`).
  - The ciphertext is bound to its table and field, not to its row: someone
    with write access to the database can swap two rows' values.
- `APIDBModule.dump`: the encrypted fields are dumped encrypted (as stored),
  or left out with no cipher: a dump never has them in clear. Their JSON keys
  are matched by simplified name (e.g. `security_encoded`), and a repository
  whose encrypted fields can't be resolved is not dumped.
- `EntityFieldCipher`: the cipher of the encrypted fields, registered per
  `Isolate` in `EntityFieldCipher.global`.
  - `EntityFieldCipherAESGCM`: AES-256-GCM. An encrypted value is
    `enc:v1:<keyId>:<base64url(nonce ‖ ciphertext ‖ tag)>`, bound to its
    table and field (associated data: `<table>.<field>`). Several keys
    support rotation: the `current` one encrypts, and any of them decrypts.
    Errors never contain a value or a key.
- `APIRoot`: registers the cipher from the config key `entity_field_encryption`
  (`current` and `keys`, each a base64 key of 32 bytes:
  `openssl rand -base64 32`). With encrypted fields and no key:
  - in development (`development: true`), a warning is logged and the values
    are stored NOT encrypted;
  - otherwise, the API doesn't start (a `StateError` that explains how to
    configure it).
  - A repository whose entity's fields are not known yet (a
    `GenericEntityHandler` with no entity seen) is not checked, and doesn't
    stop the API from starting.
  - The development plain storage is set at `initialize`, not by the
    constructor.
  - A copy in another `Isolate` (an `APIServer` worker) registers the cipher
    (and the development plain storage) at `initializeIsolateCopy`, before
    its first request.
- `APIConfig.toString`: the `entity_field_encryption` section is masked, so its
  keys aren't printed (e.g. by `APIServer.run` with `verbose`).
- `DBEntityRepository.encryptPlainFields()`: encrypts the plain values stored
  before a field was encrypted (they load as they are). Returns the number of
  entities updated. It stores each entity's current value, re-loaded just
  before, not the value read with its batch.
- `EntityHandler.encryptedFields()`: the names of the encrypted fields.
- `SchemeProvider.isEncryptedField`.
- Dependency: `pointycastle: ^4.0.0`.

## 1.39.1

A patch version: the GCS cache's files limit after parallel stores.

- `DBObjectGCSAdapter`: a store checks the cache limits after writing its
  cache file (before, it checked before the write). In a burst of parallel
  stores, the last check could run before the burst's cache files were
  written, and no later check followed: the cache stayed over
  `cacheFilesLimit`/`cacheLimit` until the next store. This also made the
  test `the files limit: parallel stores` flaky in CI.

## 1.39.0

A minor version: a `CONFLICT` response status (HTTP `409`).

- `APIResponseStatus.CONFLICT`: the request conflicts with the current state
  of the resource (e.g. registering something that already exists). Before,
  a route could only answer it as `BAD_REQUEST`, `NOT_FOUND` or `ERROR`.
  - `APIResponse.conflict()` and `APIResponse.isConflict`.
  - `APIServer`: answered as HTTP `409`, with the payload or error as its
    body.
  - `parseAPIResponseStatus`: `409` and `conflict` are `CONFLICT` (a client,
    e.g. a module proxy, gets it from the HTTP status).
  - A new enum value: an exhaustive `switch` over `APIResponseStatus` must
    handle it.

## 1.38.0

A minor version: the `bones_api` CLI runs as a standalone AOT executable
(`dart install bones_api`, `dart run bones_api@`). Before, it failed at
startup there (see https://github.com/dart-lang/sdk/issues/64955).

- CLI `create` / `info`:
  - The default project template is embedded in
    `lib/src/template/bones_api_template_data.dart` and loaded from memory
    when `bones_api_template.tar.gz` can't be resolved to a file (AOT). Before,
    `DefaultTemplate.configure()` always resolved the package URI to a file
    path.
  - `update_project_template.sh` regenerates the embedded copy with
    `tool/embed_template.dart`; a test checks it matches the archive.
- CLI `serve` / `console`:
  - Outside a JIT VM (where `Isolate.spawnUri` is unavailable) they spawn a
    `dart` process in the project directory (`dart run bones_api ...`), like
    `serve --hotreload` already did.
  - Relative `--directory`, `--config`, `--lets-encrypt-dir` and `--domain`
    paths are made absolute before being forwarded to the spawned process.
  - Before spawning, the project's dependencies are resolved and checked to
    include `bones_api`.
  - Fix: `--domain` is forwarded as `domain=directory`, the format the option
    parses (was two separate arguments, mis-parsed by `serve --hotreload`).
  - Fix: `console` awaits `getProjectDependencyVersion`, so a project that
    doesn't depend on `bones_api` is reported (the un-awaited `Future` was
    never `null`).
- `.pubignore`: excludes `tool/`.
- Project template: updated to `bones_api_template` v1.37.1:
  - Fix `api-local-dev-memory.yaml`: `db` key `sql.memory` (was `memory`, not
    a registered adapter), and `APIEntityRepositoryProvider` boots
    `DBSQLMemoryAdapter` and `DBSQLiteAdapter` too, so `bones_api serve` works
    with the memory and SQLite configs.
  - New SQLite configs: `api-local-sqlite.yaml`, `api-local-dev-sqlite.yaml`,
    `db-tables-sqlite-generated.sql`; `sqlite` test DB type
    (`env bones_api.test.db.type=sqlite dart test`).
  - Fix `bin/generate_tables_sql.dart` never exiting.

## 1.37.1

- Project template: updated `lib/src/template/bones_api_template.tar.gz` from
  `bones_api_template` v1.37.0, so `bones_api create` generates a project
  compatible with this version:
  - `pubspec.yaml`: SDK `>=3.13.5 <4.0.0`; `bones_api` ^1.37.0,
    `reflection_factory` ^2.13.0, `lints` ^6.1.0, `build_runner` ^2.16.2,
    `test` ^1.33.0 (was `bones_api` ^1.9.29, `lints` ^5.1.1).
  - `api_root.dart`: `apiConfig` as a super parameter; `module_info.dart`:
    route handlers typed with `APIRequest` (lints 6 infos).
  - Sources formatted with the current (tall-style) `dart format`.

## 1.37.0

A minor version: the `APISecurity` hooks are now awaited (see below).

- `APISecurity.onNewAPIToken` and `onLogout` return `FutureOr<void>` (were
  `void`), and are awaited: `authenticate`, `refreshAPIToken` and the logout
  of `authenticateByRequest` complete only after the hook. Before, a hook
  doing async work (e.g. storing the refresh token) ran detached: it
  outlived the request, and its error was an unhandled async error, e.g. on
  a database already closed.
  - Source compatible: an override returning `void` still compiles. A
    synchronous hook keeps the call synchronous (no `Future` added). An
    override declared `void ... async` returns a `Future` at runtime, so it
    is now awaited too: that is the behavior change.
  - A hook's error (thrown or async) is logged (`severe`), never failing the
    authentication, refresh or logout, which already happened.
  - Called with `async_extension`'s `tryCallWithValue`.

- Dependencies: `async_extension` ^1.2.25.

## 1.36.0

A minor version: `APIRequest.payloadAsBytes` changes behavior (see below).

- `APIRequest.payloadBytes`: the request body bytes as received, set by
  `APIServer` when it reads a body. These are the original bytes, not an
  encoding of the decoded `payload`, needed to verify a signature computed
  over the raw body (e.g. a webhook HMAC). Kept even when a JSON body fails
  to decode.
  - Decompressed only when the server decompresses payloads
    (`decompressPayload`); otherwise the compressed bytes, as sent.
  - `null` for an `APIRequest` built in code, and when the server reads no
    body (a request with neither `Content-Length` nor `Content-Type`, and
    not chunked).
  - Read-only (an unmodifiable view), so a route can't change what a
    signature check reads. A binary `payload` is the same buffer (not
    copied), so changing that payload in place shows here too: verify a
    binary body's signature before changing its payload.
  - Held for the life of the request next to the decoded `payload`: a
    large text or JSON body is in memory twice meanwhile.
- **Behavior change**, `APIRequest.payloadAsBytes`:
  - For a body received as text (a `String` payload, or a JSON or text
    MIME type), a copy of the bytes as received (`payloadBytes`), instead
    of a re-encoding of the decoded `payload`. A JSON body gave the
    `toString` of its `Map` (not JSON), and a body decoded as `latin1`
    differed once re-encoded as UTF-8. A route's `Uint8List` parameter
    filled from a text body (`APIModule`) now gets the body as received,
    e.g. a `text/plain; charset=latin1` body keeps its `latin1` bytes.
  - For a request built in code with a JSON MIME type, the payload encoded
    as JSON with the library's `Json` encoder (`{"a":1}`; entities,
    `DateTime`s and `toJson` objects too), instead of its `toString`
    (`{a: 1}`); one that can't be encoded as JSON still gives its
    `toString`. A `String` payload is already the JSON text: its UTF-8, not
    encoded again.
  - For a text or JSON body, a copy on each call: keep it rather than
    calling again for a large body. A binary payload (a binary body, or a
    compressed one not decompressed) is returned as it is, not a copy: the
    same buffer as `payloadBytes`.
- `APIServer`:
  - The payload helpers pass the body bytes along with the decoded payload
    (a named record), instead of discarding them.
  - A JSON body that fails to decode is logged with its length (before
    trimming) and only its first 256 characters (not cutting a surrogate
    pair), instead of all of it (it comes from the client: it may be large,
    or hold credentials).
  - A chunked body (`Transfer-Encoding: chunked`) with no `Content-Type` is
    now read (as `text/plain`), instead of ignored: a webhook sent that way
    had no `payload` nor `payloadBytes` to verify. One that arrives empty is
    still no body (`null`).
  - `Content-Encoding` is matched in any case (`GZIP`, `Identity`). Decoding
    used to throw "Unknown `Content-Encoding`" for those.
  - **Behavior change**: a compressed body (`Content-Encoding` other than
    `identity`) not decompressed (`decompressPayload` off) is now passed as
    bytes (`application/octet-stream`, `payload` and `payloadBytes` the
    compressed bytes), instead of decoded as text: garbage text, and a JSON
    body failed to decode (logged as an error, no payload).
- `DBPostgreSQLAdapter`: fix a deadlock with `postgres` 3.7 in a transaction
  that runs a cached prepared statement. The driver now picks a prepared
  statement's session by the current zone: run outside the `runTx`
  callback's zone, it is an outside call, which waits for the transaction
  to end (it used to fail). The transaction's operations may run from
  another zone, so the statement waited for its own transaction.
  `PostgreSQLConnectionTransactionWrapper` now runs cached statements in the
  `runTx` callback's zone, so they run in the transaction. When the caller
  is in another error zone (each API call has its own), the outcome is
  forwarded to the caller's zone: Dart doesn't deliver a `Future`'s error
  across error zones, so a failing statement (stale, a constraint) would
  have left the caller waiting forever.
- **Behavior change**, `ZoneField` (and so `Transaction.executingTransaction`
  and `APIRoot.currentAPIRequest`): a zone forked from a context zone, at
  any depth, is inside it and sees its value, as `zoneValues` are inherited.
  It used to see it only in the context zone itself, so code run in a zone
  forked inside a transaction (`runZoned`, `runZonedGuarded`, another error
  zone) didn't see the transaction:
  - its repository operations ran outside it, each committed apart and
    kept when the transaction aborted;
  - its `Transaction.executeBlock` opened a new transaction instead of
    joining the executing one.

  Now they join it. A `Transaction().execute` there is refused ("Already
  executing a Transaction"), as in the transaction's own zone, instead of
  running a separate transaction.

  **Check fire-and-forget work** started inside a transaction, such as an
  audit log or a background task in a `runZoned` or `runZonedGuarded`. It
  now joins the transaction: it's reverted if the transaction aborts. If
  it's added while the transaction is committing, the commit fails. Run it
  with the new `Transaction.runDetached` (`ZoneField.runDetached`) to keep
  it apart, in its own transaction, as before.
- `DBSQLMemoryAdapter`: a rolled back transaction reverts only its own
  writes. It used to roll the tables back to their versions when it began,
  which also reverted what concurrent transactions committed meanwhile.
  - Each context records the versions its writes create in the tables
    (`MapHistory`), and a rollback reverts only those
    (`MapHistory.revertVersions`).
  - A later write by another transaction to the same entry is kept: no
    lost update, whichever wrote first.
  - The next-ID counter isn't reset by a rollback, as a database sequence.
    An ID given to an aborted insert isn't given again: an entity of that
    transaction still holds it.
- `DBObjectMemoryAdapter`: the same for a canceled transaction. It used to
  roll the tables back to their versions when it began, reverting what
  concurrent transactions committed meanwhile. It now reverts only its own
  writes (`MapHistory.revertVersions`).
- Memory adapters (SQL and object):
  - A transaction is consolidated only once its commit is final. It used
    to happen in its closer, before the commit could still fail: the
    cancel that followed then left its writes in place.
  - Fixed: the queue of transactions waiting to be consolidated is now
    emptied after each consolidation. It used to grow for the life of the
    process, and each consolidation went over all of it again.
- Tests: transactions across zones and error zones, nested blocks, sub-
  transactions (another executor) and stress cases (concurrent transactions
  half aborted, deep nesting, interleaved and failing concurrent operations,
  concurrent sub-transactions), for every adapter.
  - For the memory adapters (SQL and object), also concurrent writes to the
    same entity with one transaction aborted.
- Dependencies:
  - `map_history: ^1.0.8` (`revertVersions`, and fixes to `consolidate`
    and `rollback`).
  - `postgres: ^3.7.0` (the deadlock fix above).
  - `sqlite3: ^3.9.2`, `archive: ^4.7.1`, `googleapis_auth: ^2.3.7`,
    `dart_spawner: ^1.3.1`, `coverage: ^1.16.2`.
  - `mysql1` stays at `^0.22.0`: 0.23 reads a `DECIMAL` as a `String` and
    changes how parameters and bytes are written, which the MySQL adapter
    doesn't support yet.

## 1.35.2

- `DBSQLMemoryAdapter`: single-field unique constraints
  (`@EntityField.unique()`) are now enforced as by the SQL databases:
  - On an `EntityReference` field: the entity's value (the `EntityReference`
    object) was compared with the stored value (the referenced ID), so it
    never conflicted. `EntityFieldInvalid.value` of such a violation is the
    referenced ID.
  - On a camelCase field (e.g. `externalCode`, stored as `external_code`):
    the stored entry was read by the field name only, so it never
    conflicted. **In-memory tests storing duplicates of such a field now
    fail, as they would on PostgreSQL/MySQL/SQLite.**
  - An `enum` field is compared by its stored name.

  The single-field and composite (`@EntityIndex(unique: true)`) constraints
  are now checked together: the entity's values normalized once, in their
  stored form, and a `null` value never conflicting. Values of the same
  type are now the same only by `==` (no longer also by `toString()`).
- `SetEntityRepository`: a unique `EntityReference` field compares the
  referenced ID, and a null reference never conflicts (two rows with a null
  reference were a violation; a reference by entity and one by ID could
  differ).
- Test: the unsendable-`Zone` isolate test accepts Dart 3.14's message
  (`Class: Zone`, was `_CustomZone`).

## 1.35.1

- Private fields that only memoize a public getter or method of the same
  name (`String? _origin; String get origin => _origin ??= ...`) take that
  name again, as before 1.35.0 renamed them to `*Cache`: 27 fields (e.g.
  `_hostname`, `_port`, `_origin`, `_lastPathPart`, `_fieldsNames`,
  `_fieldsWithTypeEntity`, `_totalRules`, `_tablesVersions`), and
  `APIRequest._requesterAddressResolved` (its getter's name is taken by the
  given address). Caches filled by a private helper or a differently named
  member keep `*Cache`. Behavior unchanged (private names only).
- `sqlite3: ^3.9.1` (was `^3.8.0`): its build hook now reports a failed
  native-library download from GitHub releases as the HTTP error (e.g.
  `504`), not as a hash mismatch (simolus3/sqlite3.dart#435). 3.9.0 also
  added `CommonDatabase.trace` and `Database.interrupt()`.

## 1.35.0

API/server layer clean-up (behavior-preserving):

- `APIServerWorker`: both branches of `_processAPIResponse` end in one
  `_finishResponse`; helpers renamed to what they do (`_buildShelfResponse`,
  `_disposeAndCompressResponse`, `_startServersAndInitializeAPIRoot`,
  `_errorResponse`). The `CORS` headers are set once (they were set again
  when building the headers).
- Request payload: one `_readPayloadBytes` for text and binary payloads, one
  `maxPayloadLength` check, done before copying the blocks (a single
  `Uint8List` block is still used as is).
- `APIServer.toAPIRequest`: headers and query parameters flattened by one
  helper. New constants: `APIServer.sessionIDCookieName` (`SESSIONID`),
  `headerServerTiming`, `headerKeepAlive`, `headerContentLength`,
  `headerXAPIServerWorker`; `APIRoot.apiInfoRoute` (`API-INFO`) and
  `APIRoot.defaultAuthenticationRoute` (`authenticate`).
- `APISecurity`: one `resolveMapped` chain resolving a token's credential;
  the `disposeAuthentication*` methods share one helper.
- `APIRoot`: the default-module fallback shared by `acceptsRequest` and the
  call.
- `APIServerResponseCache`: an evicted entry is removed once (not per
  alternative); one `GET` check in `cacheResponse`.
- `APICronScheduler._execute` split (`_runCalls`, `_storeRunResult`).
- `FieldsFromMap`: one lookup helper for the lower-case and simple keys.
- Private cache fields named `*Cache`, documented, declared before their
  users.

Conditions and SQL generation clean-up (behavior-preserving, the same SQL):

- `Condition`: the ordering comparisons (`>`, `>=`, `<`, `<=`) written once
  (a private enum and a private base of the `KeyCondition{GreaterThan,...}`
  classes; public API unchanged); `KeyCondition.encodeValue` in the base
  class; `ConditionParameter.matchesIn` resolves its parameters once.
- `EncodingContext.parameterValue`; `isReservedWord` by a set;
  `ConditionSQLEncoder.qualifiedColumnSQL` and shared ID/empty-set helpers.
- `SQLDialect.qualifiedColumnSQL`; `SQLGenerator.uniqueConstraintName`,
  `indexName`, `foreignKeyName` and `relationshipTableName` (the names of
  the generated indexes, constraints and relationship tables, in one place).
- `DBSQLAdapter`: the table check (`_checkDBTableScheme`), the relationship
  SQL generators and the `JOIN`s split into documented helpers.
- `DBSQLMemoryAdapter`: one select matcher; shared delete helpers.
- `APIDBModule.select`: directives, table and pagination helpers.
- Cache fields named `*Cache` and documented.

Entity model clean-up (behavior-preserving, except the fixes below):

- Entity rules: `EntityResolutionRules.merge`/`fetchTypes` and
  `EntityAccessRules` (group flattening, condition check, reversed scan)
  through shared helpers.
- `EntityHandler`: one scalar equality chain for `equalsValues` and
  `equalsValuesBasic`; the comparisons through one numeric helper; a shared
  cached field-type lookup for `GenericEntityHandler` and
  `ClassReflectionEntityHandler`; private caches named `*Cache` and
  documented.
- `Transaction`: identity sets beside the operation lists, for O(1)
  membership checks (a bulk `storeAll` was O(n²)), created once a list
  passes 16 operations (a smaller transaction scans its list, cheaper than
  allocating the sets). Memory `remove` in the benchmark: 4.9× faster.
- Cascade delete, `storeAllFromJson` (named block-size constants), the seed
  JSON helpers, the provider lookups, `IterableEntityRepository` and
  `TransactionOperation.toString`: duplicated blocks moved into helpers.
- `EntityReference`/`EntityReferenceList`, `TypeInfo` and `Map` getter
  extensions, `Time`, `EntityPagination`: duplicated code merged.
- `isEqualsIterableDeep`/`intersectsIterableDeep`: iterate instead of
  `elementAt(i)` (O(n²) on a non-`List` `Iterable`).

Adapters clean-up (behavior-preserving):

- `DBObjectAdapter`: the implementation copy-pasted in the memory,
  directory and GCS object adapters (table schemes, transactions,
  order/pagination, ID/table names and entity JSON normalization, operation
  execution), with the hooks `createAdapterException` (each adapter keeps
  its exception type), `encodeBytesAsDataURL` and `adapterLogger`.
- `DBSQLAdapter`: the schema introspection of the PostgreSQL, MySQL and
  SQLite adapters (tables names and fields references caches, relationship
  tables) over `listTablesNamesImpl`/`findFieldsReferencedTablesImpl`; the
  30 s fields references cache TTL named; `openTransactionWithPool`, the
  shared transaction defaults and `autoInsertAfterNoopUpdate`.
- `DBEntityRepository`: one `ensureStored` implementation (hooks
  `storeWithParentOperation`, `onEnsureStoredExisting`) and
  `newSelectOperation`; `getEntityRepositoriesTables` (the typo
  `getEntityRepositoresTables` kept, `@Deprecated`).
- Cache fields named `*Cache` and documented.
- New API (for subclasses of the adapters):
  - `DBSQLAdapter`: `@protected` `openTransactionWithPool`,
    `listTablesNamesImpl`, `findFieldsReferencedTablesImpl` (default: throw
    `UnsupportedError`, for an adapter that doesn't introspect a database),
    `listTablesNamesCached`, `findFieldsReferencedTablesCached`,
    `findRelationshipTables`, `autoInsertAfterNoopUpdate`; the static
    `sqlStringLiteral`.
  - `DBSQLAdapter` defaults for what was abstract: `cancelTransaction`
    (`true`), `closeTransaction` (nothing), `callCloseTransactionRequired`
    (`false`), `cancelTransactionResultWithError` (`false`),
    `throwTransactionResultWithError` (`true`), the behavior of a pooled
    driver whose transaction callback commits or rolls back (as the
    PostgreSQL, MySQL and SQLite adapters): a subclass that relied on them
    being abstract now inherits these.
  - `DBObjectAdapter`: `@protected` `executeOperation`,
    `normalizeEntityJSON`, `normalizeObjectID`, `normalizeTableName`,
    `getTableIDFieldName`, `applyTableOrderAndPagination`,
    `createAdapterException`, `encodeBytesAsDataURL`, `adapterLogger`,
    `onTransactionContextCanceled`, `onTransactionContextClosed`.
  - The object adapters' `openTransaction` stays typed as their context
    (synchronous); `cancelTransaction` of the MySQL/SQLite adapters stays
    `bool`.
- `DBSQLMemoryAdapter` keeps its own relationship-tables resolution (it
  doesn't introspect a database).

Deprecated (still working):

- `EntityHandler.graterThanValue`/`graterThanOrEqualValue`: use
  `greaterThanValue`/`greaterThanOrEqualValue`.
- `EntityRulesResolver.cotextProviders`: use `contextProviders`.
- `FieldsFromMap.getFieldsKeysInMap`'s `fieldLC`/`fieldSimple` (ignored).
- `DBAdapter.getEntityRepositoresTables`: use
  `getEntityRepositoriesTables`.

Fixes:

- `APIServerResponseCache`: the eviction (`maxMemorySize` reached) sorted
  the cached values, which hold a `List` for an entry with compressed
  alternatives: a `TypeError`. The entries are now sorted with all their
  alternatives (by total usage and memory size).
- `APIServerResponseCache`: the eviction removed the most used entries
  first (usage sorted descending): now the least used first, and among
  equally used, the largest first.
- `APIServerResponseCache`: an expired entry (file modified) was removed
  without subtracting its memory size from `totalMemorySize`.
- `APIServerConfig`: the user directory (Let's Encrypt paths) fell back to
  `Directory('~/')`, a literal `~` directory, not the home: it's resolved
  from the environment only (`resolveUserDirectory`): `USERPROFILE` then
  `HOME` on Windows, `HOME` then `USERPROFILE` elsewhere (other platforms,
  e.g. Android, used to have none).
- `APIServerConfig.normalizeHeaderValue`: the `k3` path key was ignored (a
  value at a 4-key config path returned the default): now used.
- `APIServer`: the JSON-decode error log printed the stack trace in place
  of the invalid payload (a shadowed `catch` variable).
- `IdenticalSet`: grouped elements by `hashCode`, missing an element whose
  `hashCode` changed: now by `identityHashCode`.
- `FieldsFromMap.getFieldsKeysInMap`: the given `fieldLC`/`fieldSimple`
  (of one field) were used for every field: now computed per field (the
  parameters are ignored and `@Deprecated`).
- `Condition.parse`: an escaped quote in a single-quoted string
  (`name == 'a\'b'`) failed to parse.
- `SQLDialect.toString`: lists all its fields (and a missing space).
- `APIDBModule.select`: the entities' values are HTML-escaped in its page
  (they were written as is: a `<` or `&` broke the page, and could inject
  markup).
- `GenericEntityHandler.getFieldType` with `resolveFiledName`: the entity is
  asked for the resolved field name (it was asked for the key again).
- `EntityRepositoryProvider.populateFromSource`: `workingPath` is used to
  resolve the source (and the variables) file.
- `EntityRepositoryProvider.storeAllFromJson`/`storeAllFromJsonEncoded`:
  `transaction` is used, and the `%name%` `variables` are resolved (they
  were ignored).
- `EntityReference.from`/`EntityReferenceList.from`: `entityHandlerProvider`
  is forwarded.
- `IterableEntityRepository.deleteEntity`: `transaction` is forwarded.
- `EntityAccessRules` `==`/`hashCode`: `entityFields` compared element-wise
  (it was identity).
- `EntityResolutionRules` with `allEager` and `allLazy` both `true`: invalid
  (`validate` throws `ValidateEntityRulesError`);
  `isEagerEntityType`/`isLazyEntityType` recursed forever on it. A `merge`
  of one side's `allEager` with the other's `allLazy` drops the conflict as
  a same-flag one: both sides tolerant, both flags dropped; one tolerant, it
  yields its flag; neither, it throws.
- `DBPostgreSQLAdapter.doCountSQL`: a result without a row threw a
  `StateError`: now `0`, as the SQLite and MySQL adapters.
- `DBPostgreSQLAdapter`: the ID sequence fix after an update's auto-insert
  used `max(id)`, failing for a table whose ID column isn't `id`: now the
  table's (quoted) ID column.
- `DBPostgreSQLAdapter`, `DBMySQLAdapter`: the schema introspection
  queries interpolated the table (and database) names into SQL string
  literals unescaped: a `'` in a name broke (or changed) the query. Now
  escaped by `DBSQLAdapter.sqlStringLiteral`: the `'` doubled, and for
  MySQL (`DBMySQLAdapter.mysqlStringLiteral`; its default `sql_mode` makes
  `\` an escape in literals) also the `\`. The queries are otherwise the
  same (MySQL's foreign keys query lost two trailing spaces).

## 1.34.0

`null` and `[]` mean the same in a condition: an empty set for `=~`/`!~`, a
`null` for `==`/`!=`. Behavior changes, on every DB adapter, for any field
(a number, a text, a relationship, a path through one):

| Condition | Now | Was |
|---|---|---|
| `x =~ null`, `x =~ ?` with `null` | none (as `x =~ []`) | `IS NULL` |
| `x !~ null`, `x !~ ?` with `null` | all (as `x !~ []`) | `IS NOT NULL` |
| `x == []`, `x == ?` with `[]` | `IS NULL` (as `x == null`) | memory: none |
| `x != []`, `x != ?` with `[]` | `IS NOT NULL` (as `x != null`) | memory: all |

(SQL already encoded `== []` / `!= []` as `IS NULL` / `IS NOT NULL`.)

An explicit `null` element is kept: `number =~ [null]` / `=~ [3, null]`
(also a parameter `[null]`) still match a `null` (`IS NULL`), except for a
relationship field:

- A relationship field (a to-one: an entity or an `EntityReference`; a
  to-many: a `List` of entities or an `EntityReferenceList`) is compared by
  the IDs of its related entities, which are never `null`: a `null` element
  is ignored. `store =~ [null]` matches none and `store =~ [1, null]` is
  `store =~ [1]` (it was `IS NULL`, "without a related entity"). Use
  `store == null` / `store != null` (or `== []` / `!= []`) for "without" /
  "with" a related entity. (`KeyCondition.isRelationshipKey`.)
  A relationship field is resolved by its declared type, on memory and SQL
  alike (`KeyCondition.isRelationshipType`): an `EntityReference`, an
  `EntityReferenceList`, an entity type, or a `List` of one (not a `List`
  of enums or of other classes); on SQL not by the DB's foreign keys (a
  to-one may have none, e.g. `User.photo`, a `String` ID).
- `==`/`!=` with a single-element list is with its element, as SQL
  already did: `store == [7]` is `store == 7` (memory matched none). Not
  for a list or binary field (a `List<String>`, a `Uint8List`): it's
  compared with the list as a whole (`tags == ["a"]` doesn't match
  `["a", "b"]`).
- An `EntityReference` (or an `EntityReferenceList`) as a parameter is
  compared by its ID(s), with `=~`/`!~` (also of a path ending in a
  reference: `owner.userInfo =~ ?`) and with `==`/`!=` (a reference, or a
  reference list with up to 1 ID: as `== [1, 3]`, more IDs aren't a
  single value). They matched none (SQL: `IS NULL`).
- `== []` is `IS NULL` also for a list or binary field (an empty
  `List<String>`, an empty `Uint8List`, is not `== []`). A missing named
  parameter (`x =~ ?:a` without `a`) is a `null`: an empty set.
- Memory: a path through a to-one whose row is missing (only its ID) is
  its ID for the ID field and a `null` for other fields, as a SQL outer
  join; it failed.
- `==`/`!=` with a parameter list of 2 or more values isn't a single value:
  SQL fails (unchanged), and memory matches none (it compared any element).
- Fix (SQL): an enum or an entity in a one-element list (`roles.type == ?`
  with `[RoleType.admin]`, `photo == ?` with `[photo]`) was compared as its
  text (`toString`), not its name / ID.
- Fix (memory): a list field with a `null` element (`['a', null]`) was
  `== null` (any element `null`); a list is a value, not `null`.
- Fix (SQL, 1.33.0 regression): a query through a to-many relationship,
  without an explicit order (`orderByID: null`), lost the ID order its
  `JOIN` had: its IDs subquery (`id IN ( SELECT ... )`) may not keep the
  table order (PostgreSQL's hash semi-join). It's ordered by ID again (as
  memory).
- Fix: `store == ?` with `[]` (a to-one entity) failed resolving `[]` as an
  entity's ID (memory). A list as a single entity's value: `[]` is `null`,
  `[x]` is `x`.
- Fix (SQL): an entity as a parameter of a `String`/`int` ID column (a
  to-one without a foreign key, `photo == ?` with a `Photo`) was compared
  as its text (`toString`), not its ID.
- Fix (memory): a to-one whose entity is stored by another adapter (a
  `Photo` in an object storage) was resolved as `null`: `photo == null`
  matched every user, and `photo =~ [id]` none. Its ID is kept, as a SQL
  column. And a `String` ID for an entity-typed key (`photo =~ ["<id>"]`)
  failed resolving it as an entity.
- `KeyConditionINBase.valuesAsList(null)` is `[]` (it was `[null]`).

Tests:

- 'Relationship operators: by ID, on every adapter', on all the DB
  adapters, with the expected results computed from a model (each entity's
  set of related IDs), each also checked through `!(...)`: `=~`/`!~` with
  `[]`, `null`, `[null]`, an ID, `[id]`, `[id1, id2]`, `[id, null]` (as
  literals, and as `?` and `?:name` parameters), and entities as parameters;
  `==`/`!=` with `null`, `[]` (literals and parameters) and IDs; `Set`
  parameters, `EntityReference`/`EntityReferenceList` parameters, `== [id]`,
  and `&&`/`||` combinations. Over a to-many `EntityReferenceList`
  (`Address.closedStores`), a to-many `List` (`Address.stores`), a to-one
  entity (`Store.owner`), a to-one `EntityReference` (`User.userInfo`), and
  a to-one with a `String` ID without a foreign key (`User.photo`); a path
  ending in a reference (`owner.userInfo`) with references as parameters;
  and a to-many's `countByQuery` and `limit`/`offset` pages.
- 'Operators: the same results on every adapter': `=~ null`, `!~ null`,
  `=~ [null]`, `== []`, `!= []`, `== [v]`, `=~ [v]` and their parameters,
  over text, numbers, a to-one's and a to-many's fields.
- Unit: `==`/`!=` with a list on a list or binary field (as a whole).

Known differences (unchanged):

- 2 to-many relationships in one condition (`closedStores =~ [1] &&
  stores =~ [2]`) fail on SQL (one relationship table is joined): see
  1.33.0.
- A `String` ID for an integer-ID relationship (`owner == ?` with `'1'`)
  matches on SQL (the DB converts it), and not in memory (`'1'` isn't
  `1`).
- Matching entity objects (not a DB adapter: `Condition.matchesEntity`)
  doesn't unpack an `EntityReferenceList` field to its IDs.
- A path through a to-one stored by another adapter (`photo.data`, a
  `Photo` in an object storage) isn't supported (an error, on every
  adapter).

## 1.33.0

The condition operators give the same results on every DB adapter (memory,
SQLite, PostgreSQL, MySQL), except the known differences below. Behavior
changes:

- SQL: a query through a to-many relationship returns each entity once (it
  returned one per matching related row): its `JOIN`s are in a subquery,
  `id IN ( SELECT id ... JOIN ... WHERE cond )`. So `countByQuery`, `limit`
  and pagination also count each entity once.
- SQL: a comparison with `null` through a relationship (`owner.level ==
  null`, `=~ null`, `=~ [x, null]`, a `null` parameter) uses an outer join:
  a missing related entity (a `null` owner, or no rows of a to-many
  relationship) is a `null` field, so it matches, as in memory, and as `!=`
  and `!~` already did (since 1.32.0). It was an inner join: `== null`
  missed it while `!= x` matched it.
- SQL fix: a to-many relationship through a to-one one
  (`owner.roles.type`) joined its relationship table to the main table
  (`user__roles__rel.role = store.id`), not to the to-one's
  (`user__roles__rel.user = user.id`): it matched the wrong rows.
- SQL fix: a `DELETE` through a relationship (to-one, `deleteByQuery(
  'owner.email == ?')`, or to-many) was invalid SQL (`DELETE ... JOIN`): its
  `JOIN`s are now in the subquery of the IDs too (MySQL: in a derived
  table, as a `DELETE` can't select from its own table).
- SQL fix: a number or a decimal `String` compared with a `Decimal` field
  (`roles.value == "1.5"`) was resolved as `null` (`IS NULL`).
- Memory: a to-many relationship is compared one related entity at a time
  (as a SQL join of its rows), and one without related entities as one row
  of `null`s (as a SQL outer join):
  - `roles.type == null` and `roles.type =~ [null]` match a user without
    roles, and `roles.type != null` and `!~ [null]` don't (they did).
    `!= "admin"` and `!~ ["admin"]` still match it.
  - `roles.type == ?` with a list parameter (`[['guest']]`, `[[null]]`)
    compares each related entity's value with it, as a field's
    `number == ?` does (it matched nothing).
  - Only a to-many relationship (`KeyCondition.hasToManyInKeyPath`, by the
    declared field types): an empty list field (`List<String>`,
    `Uint8List`) is still a value, not a `null`.
- Memory fix: `deleteByQuery` through a to-many relationship, of a table
  without to-one references (`address`: `stores.name == ?`), deleted
  nothing (its relationships weren't resolved, as a select does).
- Memory: a `Decimal` field compares by value: `value == 1.5`,
  `value =~ [1.5, 3]` and `value == ?` with a `Decimal` matched nothing (an
  entity's map keeps it as a `String`; `EntityHandler.equalsValues*` now
  compare a `DynamicNumber` with a number or a plain decimal `String` by
  value).

Known differences (SQL):

- 2 conditions over the same to-many relationship
  (`roles.type == "admin" && roles.type == "guest"`) are, in memory, each
  any related entity, and on SQL the same joined row (so this matches
  nothing on SQL). Prefer one condition (`roles.type =~ [...]`), or `!(...)`
  (a subquery each).
- 2 to-many relationships to the same table in one query
  (`address.stores` and `address.closedStores`, both to `store`) share one
  `JOIN`: `stores.name == "a" && closedStores.name == "b"` compares both
  with the same row.
- A path that reaches the main table again (`store`: `owner.address.stores
  .name`) has a duplicated table alias: an error on SQL.

- Tests: 'Operators: the same results on every adapter', on all the DB
  adapters: ~240 conditions, each also checked through `!(...)` (its
  complement), as a sorted list (an entity selected twice fails), and
  `x == null` / `x != null` checked to split the entities. `==`, `!=`,
  `=~`, `!~`, `>`, `>=`, `<`, `<=`, `!`, `&&`, `||` and groups; a literal, a
  single value, a list, `null`, `[null]`, a list with a `null`, `[]`, a
  regexp (`/.../`, `/.../i`), and the parameters `?`, `?:name`, `/?/` and
  `/?:name/` (also `null`, `[]` and a list with `==`). Over text, a nullable
  number, a date, an enum, a bool, a nullable decimal (also as a `String`),
  a nullable to-one relationship (by its ID, a field of it,
  `owner.address.city` 2 relationships away), a to-many one (`roles`, also
  a user without any), and a to-many through a to-one (`owner.roles`). And
  `countByQuery`, `limit`/`offset`, and `deleteByQuery` through a to-one
  and a to-many relationship.

## 1.32.1

- Fix (1.32.0 regression): on SQL an empty `IN` list was written as a
  `null`: `x =~ ?` with `[]` was `x IS NULL` (matching the rows with a
  `NULL`, instead of none), and `x !~ ?` with `[]` was `x IS NOT NULL`
  (excluding them). Now `=~ []` is `FALSE` and `!~ []` is `TRUE`, as when
  matched in memory. (1.31.0 wrote `x IN ( null )` and `x NOT IN ( null )`,
  both matching nothing.) Also a literal `x =~ []` (was `x IS NULL`).
  - A `null` is still `IS NULL`: `x =~ null` (a parameter's `null`) and
    `x =~ [null]`. `resolveValueToType(null, valueAsList: true)` is now
    `[null]` (was `[]`, indistinguishable from an empty list).
  - Note: a `deleteByQuery('x !~ ?', [[]])` now deletes every row (as
    matched in memory); 1.31.0's `NOT IN ( null )` deleted none.
- New tests: the empty lists' SQL (`bones_api_condition_not_test.dart`), and
  on every `SQLAdapter` (memory, SQLite, PostgreSQL, MySQL): `=~ []`,
  `!~ []`, `!(x =~ [])`, a reference column (`owner =~ []`), through a
  relationship (`owner.email =~ []`, `!~ []` and `!( ... )`: the JOIN and
  the subquery) and a to-many one (`roles =~ []`, `!(roles =~ [])`), in an
  `||`, and a `null` parameter.

## 1.32.0

- **Breaking (query results):** the negated operators also match a `null`
  field (or a missing related entity), the same in every `SQLAdapter`:
  - SQL: `x != v` is `( x != v OR x IS NULL )`, `x !~ [...]` is
    `( x NOT IN (...) OR x IS NULL )` and `x !~ /re/` is
    `( NOT <match> OR x IS NULL )`. Before, a `null` column didn't match
    them in SQL, but did in `DBSQLMemoryAdapter`. `x != null` is still
    `IS NOT NULL`.
  - `x !~ /re/` (1.31.0: matched neither `=~` nor `!~`) now matches a `null`.
  - A negated operator's `JOIN`s are outer (`KeyCondition.isNegated`).
  - Through a to-many relationship they compare each related entity, also
    without any (as a SQL outer join): `roles.type != "admin"` matches the
    users with some role that isn't admin, or without roles (memory: before,
    `!=` matched any user, and `!~ [...]` "none in").
- New: negation, `!`, of a parenthesized condition or a single comparison:
  `!(a == 1 || b == 2)`, `!name =~ /^x/`, nested `!(a && !(b))`.
  `!a == 1 && b == 2` is `(!(a == 1)) && b == 2`.
  - `ConditionNOT`: the complement of its condition, also when it's unknown
    (a `null` field or a missing related entity). Through a to-many
    relationship, "none matches": `!(roles.type == "admin")` matches the users
    without an admin role.
  - SQL: of the main table's fields, `NOT COALESCE(( cond ), FALSE)`; through
    other tables, `id NOT IN ( SELECT id FROM ... WHERE cond )`, with the
    subquery's own `JOIN`s (MySQL, `SQLDialect.subqueryAsDerivedTable`: in a
    derived table, also for a `DELETE`).
  - `EncodingContext.sub`: a sub-context sharing its parent's parameters and
    placeholders. `ConditionSQLEncoder.subqueryFromSQL`: the `FROM` clause of
    a subquery, from the adapter (`DBSQLAdapter._fromSQL`, also used by
    `_generateSQLFrom`).
  - `ConditionEncoder.encodeConditionNOT`: not abstract (throws a
    `ConditionEncodingError`), for the existing subclasses.
- Fix: in memory, `==` over a to-many relationship compared the whole list
  with the value (`roles.type == "admin"` matched nothing); now any of them,
  as in SQL.
- Fix: in memory, a comparison (`>`, `>=`, `<`, `<=`) with a `null` field
  threw an `ArgumentError`; now it doesn't match, as in SQL. Over a to-many
  relationship (a list) it also threw; now any element, as in SQL.
- Fix: a `null` in an `IN` list is as `IS NULL`, as in memory: SQL
  `x =~ [1, null]` is `( x IN (1) OR x IS NULL )` (`IN (1, NULL)` didn't
  match a `NULL`), and `x !~ [1, null]` is `( x NOT IN (1) AND x IS NOT NULL )`
  (`NOT IN (1, NULL)` matches nothing). Also of a parameter's list.
- Fix: the conditions of a group (`&&`, `||`) are encoded one after another:
  one resolved asynchronously (e.g. a `TableScheme` not cached yet) could be
  written after the next one.
- The main table's ID (never `NULL`) has no `OR id IS NULL`, and `!` of an ID
  condition is a plain `NOT ( ... )`.
- README: "Negation and `null`".
- New tests: `bones_api_condition_not_test.dart` (parsing, round trips,
  matching, the SQL), and on every `SQLAdapter` (memory, SQLite, PostgreSQL,
  MySQL): `!` over fields, to-one and to-many relationships, nested, with
  parameters, a `DELETE`, the complement of each condition, and the `null`s
  of the negated operators.

## 1.31.0

- New: regular expression conditions in queries: `field =~ /pattern/flags`
  (matches) and `field !~ /pattern/flags` (does not match), e.g.
  `email =~ /@corp\.com$/i`. A value between `/` makes `=~`/`!~` a regexp;
  any other value is still `IN`/`NOT IN`.
  - The pattern can be a parameter: `/?/`, `/?#1/` or `/?:name/`, whose value
    is a `String` or a `RegExp` (its case flag is used).
  - The only flag is `i`. In a pattern, `\/` is a `/`.
  - `KeyConditionRegExp`: the same matching in every `SQLAdapter`
    (PostgreSQL's semantics): anywhere in the value, `.` also matches a line
    terminator, `^`/`$` only at the start/end of the whole value. A non-text
    field is matched by its text (an enum by its name, an entity reference by
    its ID); a `null` field matches neither `=~` nor `!~`. The pattern is
    always a SQL parameter.
  - `SQLDialect.regExpSyntax` (`SQLRegExpSyntax`): PostgreSQL `~`/`~*` (a
    non-text column cast to `TEXT`), with `\b`/`\B` rewritten as `\y`/`\Y`
    (a backspace/backslash in PostgreSQL); MySQL 8.0.4+
    `REGEXP_LIKE(..., 'cn'/'in')` with `$` rewritten as `\z` (ICU's `$` also
    matches before a final line terminator); SQLite a
    `regexp(pattern, value, flags)` function, registered by `DBSQLiteAdapter`
    on its connection (also `value REGEXP pattern`); and `DBSQLMemoryAdapter`
    matches the condition in memory.
  - `ConditionEncoder.encodeKeyConditionRegExp`: not abstract (throws a
    `ConditionEncodingError`), for the existing subclasses.
- A `RegExp` as an `==`/`!=`/`IN` parameter (`field =~ ?`) is now an
  `ArgumentError` (it was compared as its `toString`): a regexp parameter is
  written between `/` (`field =~ /?/`).
- Fix: 2 positional parameters (`?`) of the same field shared one SQL
  placeholder, bound to the 1st value: `id > ? && id < ?` with `[1, 10]` was
  `id > 1 AND id < 1` (also `=~ ?`/`!~ ?` lists). `resolveParameterValue`
  reuses a placeholder only for the same value (otherwise a new key,
  `ConditionEncoder.newParameterKey`), and `ConditionParameter.getValue`
  resolves a positional `?` by its position when there are positional
  parameters (`DBSQLMemoryAdapter` also passes them when deleting).
- Fix: `selectFirstByQuery` (`EntitySource`, `EntityRepository`) dropped the
  `positionalParameters` (not passed to `selectByQuery`).
- README: the query conditions syntax.
- New tests: `bones_api_condition_regexp_test.dart` (parsing, encoding,
  matching and the SQL of each dialect), and the regexp conditions on every
  `SQLAdapter` (memory, SQLite, PostgreSQL, MySQL).

## 1.30.2

- Fix: a transaction opened before `Transaction.execute`/`executeOrError`
  (by its operations, e.g. `store(o, transaction: t)` then `t.execute(...)`)
  hung the caller when its adapter's `COMMIT` failed asynchronously
  (PostgreSQL, MySQL, SQLite). The adapter sets the `transactionResult` (its
  `COMMIT`) when it opens the transaction, in the caller's error `Zone`, and
  the commit listened to it inside the transaction's error `Zone`: the error
  was only reported as uncaught in the caller's zone, and `execute` never
  completed. The same for an aborted transaction (a block error) whose
  rollback fails (as the adapters do): `execute` and its `resultFuture` never
  completed. And for `commit` called from another error zone.
  - `Transaction.transactionResult` is now a getter/setter that records the
    `Zone` where it's set: a `Future` is listened to inside that zone, and
    its value or error forwarded to the zone of the commit (or abort).
- Fix: `DBSQLMemoryAdapter.resolveTransactionResult` checked
  `is! TransactionAbortedError` on the `Future` of
  `super.resolveTransactionResult` (always `true`): the context of an aborted
  transaction, already cancelled (rolled back and disposed), was also
  "consolidated" and disposed a 2nd time (miscounting
  `poolDisposedElementsCount`). The check is now on the transaction's result.
- New tests: a failing `COMMIT` of a transaction opened before `execute` /
  `executeOrError` (memory, SQLite, PostgreSQL, MySQL), with `commit` called
  directly, and its rollback; a `transactionResult` set in another error zone
  (`execute`, concurrent `commit`s, abort); the memory adapter's aborted and
  committed `resolveTransactionResult`.

## 1.30.1

- Fix: an asynchronous commit failure in `Transaction.execute`/`executeOrError`
  hung the caller; it now reaches the caller, and the transaction is finished
  (`isFinished`, `resultFuture`). The commit runs inside the transaction's
  error `Zone`, and Dart never delivers a `Future`'s error across error zones:
  it was only reported as an uncaught error (`[Transaction ERROR]`), and
  `execute` never completed. This covers both a failing closer and an adapter's
  failing `COMMIT` (its `transactionResult`: PostgreSQL, MySQL, SQLite), and
  also `Transaction.executeBlock` and the repository operations that use it.
  A synchronous result (or error) is still returned (or thrown) synchronously,
  and a commit error is still never passed to `onError`.
- `Transaction`: a failed commit (sync or async, also from `commit` called
  directly) finishes the transaction as aborted, with a
  `TransactionAbortedError` (`reason: 'Commit failed'`) wrapping the commit
  error (also in `error`): `isCommitting` is no longer left `true`, the
  `transactionFuture` (if not completed yet) and `resultFuture` complete, and
  `executingTransaction` is cleared. A concurrent 2nd `commit` then returns
  `null` (as for an aborted transaction).
- `Transaction`: the `resultFuture` of an aborted transaction now completes
  also when the adapter fails its `transactionResult` (the rollback of the
  PostgreSQL/MySQL/SQLite adapters): it never completed.
- `Transaction`: an adapter's `COMMIT` error notified to an auto-commit
  transaction no longer re-commits it (which only returned the failing
  `transactionResult` again, as an unlistened, uncaught error).
- `Transaction.toString`: no infinite recursion when its `abortError` wraps an
  error that describes the transaction (a failed `COMMIT`'s
  `DBAdapterException`).
- New tests: an asynchronous and a synchronous failing commit (`execute`,
  `executeOrError`, `executeBlock`, `commit`, auto-commit), a failing
  `transactionResult` (with and without a block error), the transactions after
  a failed commit, an asynchronous successful commit, and synchronous results.
  With a real failing `COMMIT`: SQLite (a deferred foreign key), PostgreSQL (a
  deferred unique constraint) and MySQL (the connection closed before the
  `COMMIT`).

- Dependencies:
  - Updated `swiss_knife` to ^3.4.2 (bug fixes; of them `bones_api` is only
    affected by `MimeType.parse`: `mp3` is `audio/mpeg`, the `jpeg`/`txt`
    aliases keep the charset, and `'/foo'` is invalid).
  - Updated `mercury_client` to ^2.4.1: a `String` request body is encoded
    with the `Content-Type` charset (`APIModuleProxyHttpCaller` sends JSON,
    still UTF-8), and on the VM binary responses (images other than SVG,
    audio, video, fonts) stay bytes even with a `charset`.
  - Updated `args_simple` to ^1.3.0 (`--` ends the options, `--key=value` is
    split, `-D`/`-P` properties only with `=`/`:`): `APIServerConfig.fromArgs`
    reads only named options and flags, unaffected.
  - Updated `graph_explorer` to ^1.2.0 and `ascii_art_tree` to ^1.1.3: the
    `SQLBuilder` hierarchical order (`toHierarchicalOrder`) uses a stable
    `sortByInputDependency` (tied SQLs keep their order; the order is still
    validated, with its fallback).
  - Updated `dart_spawner` to ^1.3.0: the CLI's spawned isolates
    (`spawnDartScript`, used by `bones_api serve`/`console`) are no longer
    reported as exited (`exitCode` 0) when they don't answer a ping within
    2s with the VM service enabled.
  - `build_runner` kept at ^2.16.2: 2.17 requires `build` 5, and
    `reflection_factory` 2.13 requires `build` ^4.

## 1.30.0

- `Transaction.execute`/`executeOrError`: a commit that fails synchronously
  (e.g. a synchronous closer, as with the memory/SQLite adapters) now reaches
  the caller. It was passed to the `onError` of the internal `asyncTry` and
  swallowed: the block's result was returned as if the commit succeeded
  (`async_extension` 1.2.24 fix: an `onFinally` error replaces the result, as
  in a Dart `try/finally`). A commit error is never passed to `onError`.
- `DBMySQLAdapter`:
  - Adapted to `mysql1` 0.22: `Result` (was `Results`, deprecated),
    `ResultRow.toColumnMap()`/`row[name]` (was the deprecated `fields`), a
    non-null `affectedRows`. `DBMySqlConnectionWrapper.query`/`queryMulti`
    return `Future<Result>` (the same type: `Results` is a `typedef` of it).
  - A connection whose query fails with anything but a `MySqlException` (a
    timeout, a socket error) is marked closed, so the pool discards it:
    `mysql1` (since 0.21) closes it in that case, without exposing it.
  - Note: since `mysql1` 0.21 query parameters are written into the SQL as
    literals (no prepared statements), and a `DateTime` is sent with its
    fractional seconds, which the server rounds to the column precision
    (`TIMESTAMP`: whole seconds). It used to be truncated.
- `Time`: the comparison operators are typed `bool`, and `+`/`-` `Time`
  (they were `dynamic`).
- `lints` 6: explicit types (`strict_top_level_inference`) and null-aware
  elements (`use_null_aware_elements`).
- `decodeQueryStringParameters`: split each pair on the first `=` only
  (`a=b=c` decoded to `{'a': 'b'}`; now `{'a': 'b=c'}`), as `swiss_knife`
  3.4.1 fixed in its `decodeQueryString`.
- `APIModuleProxyHttpCaller` (responses): with `swiss_knife` 3.4.1 an
  `application/xhtml+xml` response is a `MimeType` with `isXHTML` (it parsed as
  `application/xhtml`): it's read as text, never decoded as JSON.
- New tests for a failing commit in `Transaction.execute` (sync and async),
  and for a MySQL connection closed by `mysql1`.
- GitHub Actions: `dart-lang/setup-dart@v1.8.1`.
  - Fixed the intermittent hang of the `test_vm (unit)` job:
    `bones_api_utils_weaklist_test` opened a VM service connection per GC
    and never disposed them. The `test_vm` jobs' timeout is now 12 min.

- Dependencies:
  - Updated `async_extension` to ^1.2.24.
  - Updated `swiss_knife` to ^3.4.1 (of its behaviour fixes only the
    `MimeType` one above affects `bones_api`).
  - Updated `mysql1` to ^0.22.0.
  - Updated `gcloud` to ^0.9.0.
  - Updated `archive` to ^4.6.0 (only its encoder is used: its decoders'
    new error contract doesn't apply).
  - Updated `args_simple` to ^1.2.1.
  - Updated `ascii_art_tree` to ^1.1.1.
  - Updated `dart_spawner` to ^1.2.1.
  - Updated `graph_explorer` to ^1.1.2.
  - Updated `lints` to ^6.1.0.
  - `build_runner` kept at ^2.16.2: 2.17 requires `build` 5, and
    `reflection_factory` 2.13 requires `build` ^4.

## 1.29.1

- Dependencies:
  - Updated `async_events` to ^1.4.0.
  - Updated `statistics` to ^1.2.2.
  - Updated `data_serializer` to ^1.2.3.
  - Updated `mercury_client` to ^2.4.0.
  - Updated `resource_portable` to ^3.1.4.
  - Updated `shelf_letsencrypt` to ^2.0.8: since 2.0.4 (owner-only private
    keys) it imported `dart:ffi`, failing the web compilation of code
    importing `bones_api_server.dart` (like the browser tests).
  - Updated `shelf` to ^1.4.3.
  - Updated `shelf_static` to ^1.2.0.
  - Updated `meta` to ^1.19.0.
  - Updated `petitparser` to ^7.1.0.
  - Updated `mime` to ^2.1.0.
  - Updated `postgres` to ^3.5.20.
  - Updated `sqlite3` to ^3.8.0.
  - Updated `yaml` to ^3.1.4.
  - Updated `crypto` to ^3.0.8.
  - Updated `archive` to ^4.5.2.
  - Updated `googleapis_auth` to ^2.3.5.
  - Updated `_discoveryapis_commons` to ^1.0.8.
  - Updated `web` to ^1.1.2.
  - Updated `test` to ^1.33.0.
  - Updated `coverage` to ^1.16.0.
  - Updated `vm_service` to ^15.4.0.

## 1.29.0

- A route refused by an `APIRouteAuthenticatedRule` (or a subclass, like
  `APIRoutePermissionTypeRule`) because the request is not authenticated (no
  credential, or an invalid or expired token) now requires authentication:
  `401` with `WWW-Authenticate: Bearer realm="API"` and the body
  `UNAUTHORIZED: Not authenticated`. It was a `403`, the same as an
  authenticated request refused, so a client could not tell a lost login from
  a refused access. `Bearer`: no browser prompt (unlike `Basic`).
  - Whatever the order of the rules: also when another rule refuses it first
    (a route's own rules come before its module's global ones).
  - Any other refusal by a route's rules is still a `403`
    (`UNAUTHORIZED: Rules issues ...`).
  - Not only HTTP: an `APIRoot.call` / `doCall` of such a route now returns
    the message as the `APIResponse.error` (was the `payload`), with
    `requiresAuthentication` and `authenticationType` `Bearer`.
  - `APIRouteHandler.isUnauthenticatedRefusal`.
  - `APIRouteAuthenticatedRule.isAuthenticated`.
- Fix: `APIServer`: a blank `authenticationRealm` now defaults to `API` (it
  checked the authentication type instead).

## 1.28.1

- Fix: `generateTables` failing the initialization (PostgreSQL:
  `42703: column "..." does not exist`) for an existing table without a
  column added to the entity later, with an index over it: the
  `CREATE TABLE IF NOT EXISTS` doesn't add the column, and its
  `CREATE INDEX` failed.
  - `DBSQLAdapter.populateTables`: a failing `CREATE INDEX` over columns
    missing in its (existing) table is skipped, with a warning, when
    `checkTables` is pending: it then reports the missing columns (and
    indexes), with the SQLs to fix them. Without `checkTables`: an error
    naming the missing columns.
  - New `DBSQLAdapter.extractCreateIndexInSQL`.

## 1.28.0

- Brotli (`br`) response compression, using `brotli_fast` (pure Dart),
  next to GZip:
  - The encoding is negotiated with the request's `Accept-Encoding`
    (q-values, `q=0` and `*` respected): the best one in
    `APIServerConfig.compressionEncodings` (default `[br, gzip]`; on a tie
    the server order wins).
  - API responses (JSON included) are compressed in one place, with the
    headers of the final response (`compressResponse`), and static files
    by `createCompressionMiddleware`. `HEAD` responses only get the `Vary`.
  - A large Brotli or GZip encoding runs in a background `Isolate`
    (`APIBrotli.encodeAsync`, `APIGZip.encodeAsync`), not blocking the
    server's event loop: from about 1.5ms of encoding
    (`APIBrotli.isolateMinLength`: 32 KB at quality `9`+, 64 KB at `6`+,
    256 KB below; `APIGZip.isolateMinLength`: 192 KB at level `9`, 384 KB at
    `6`+, 768 KB below). Concurrent requests for the same cached file share
    one encoding.
  - The encodings run in `compressionIsolatePool` (shared by Brotli and
    GZip), a new `APIIsolatePool` (`bones_api_utils_isolate_pool.dart`):
    long-lived workers (the Brotli encoder tables are initialized once per
    worker, ~2.5ms saved per encoding at quality `9`), at most
    `maxIsolates` (default: half of the processors divided by the server
    workers, `2..4`, `APIIsolatePool.defaultMaxIsolatesFor`; set by each
    `APIServerWorker`, `configureCompressionIsolatePool`) with the other
    encodings queued, and workers idle for `idleTimeout` (default 30s) exit.
    With 30 concurrent 256 KB q9 encodings, the event loop stalls at most
    ~2ms (~60-100ms spawning an isolate per encoding, ~400ms encoding
    inline); with 30 concurrent 1 MB GZip level `4`, ~2ms (~67ms inline).
  - The static files cache keeps the identity, `gzip` and `br` variants of
    each file (a `gzip` file is transcoded to `br` when preferred).
  - If the Brotli encoder fails, the next accepted encoding is used (the
    static files cache doesn't retry a failed conversion). A cached file
    with an encoding that can't be decoded (e.g., `deflate`) is only served
    to the requests accepting it.
  - Static files: the higher quality (Brotli `9`+, GZip `7`) is only used
    for the responses that will be cached (`APIServerResponseCache.isCacheable`,
    which now checks the uncompressed length, `uncompressedContentLength`).
- Fix: a JSON payload of 512+ bytes was always sent GZip-compressed, even
  without `Accept-Encoding: gzip` in the request. Now it's compressed only
  with an accepted encoding.
  - `APIServer.resolveBody`/`resolveBodySync` called without the new
    `compression` parameter keep the old behavior (GZip).
- Fix: a large JSON error body (`APIResponse.error`) was GZip-compressed
  without a `Content-Encoding` header. Now it's compressed once, with it.
- Fix: responses without a full body (`206 Partial Content`, a
  `Content-Range`, `204`, `304`) are not compressed (`Range` requests of
  static files).
- Fix: a cached compressed `404` body is served with its `Content-Encoding`,
  and only to requests accepting it.
- Fix: a request whose `APIResponse` has a failing `Future` payload never
  got a response (it hung): the error of a `Future` created in the
  `APIRoot.call` error `Zone` was not delivered to `APIServer.resolveBody`
  (only logged as an uncaught error). Now it's a `500` error response.
  - `APIResponse.payloadZone`/`runInPayloadZone`: the `Zone` where a
    `Future` payload was created, to listen to it.
- `Accept-Encoding` is parsed (it was a substring match: `gzip;q=0` was
  taken as accepting `gzip`). `x-gzip` is taken as `gzip`.
- `Vary: Accept-Encoding` is sent with responses that can be compressed.
- `APIServerConfig`:
  - `compressionEncodings` (`--compression-encodings br,gzip`,
    `server.compression_encodings`): an empty list, `false` (or `none`,
    `off`, `no`) disables the response compression (also the `HttpServer.autoCompress` GZip, which is
    disabled when `gzip` is not listed). Unknown encodings are ignored
    (logged); if none is known, the defaults are used.
  - `brotliQuality` (`--brotli-quality 5`, `server.brotli_quality`;
    `0..11`, default `5`). Cached static files use at least `9`
    (and GZip level `7`, as before).
- Request payloads with `Content-Encoding: br` are decompressed
  (`decompressPayload`), with `maxPayloadLength` enforced while decoding
  (`APIServer.defaultMaxBrotliPayloadLength`, 64 MB, if not defined: a few
  bytes of Brotli can decode to GBs). Decoded in the `compressionIsolatePool`
  (`APIBrotli.decodeAsync`), not blocking the event loop.
- New `bones_api_utils_compression.dart` (exported by
  `bones_api_server.dart`): `APIContentEncoding`, `APIResponseCompression`,
  `APIBrotli`, `APIGZip`, `compressionIsolatePool`,
  `configureCompressionIsolatePool`, `parseAcceptEncoding`,
  `resolveContentEncoding`, `normalizeContentCoding`, `compressResponse`,
  `createCompressionMiddleware`, `mergeVaryHeader`. And
  `bones_api_utils_isolate_pool.dart`: `APIIsolatePool`.
- **Dart SDK `>=3.13.5`** (required by `brotli_fast`).
  - Sources reformatted for the 3.13 language version, and
    `prefer_initializing_formals` applied (private named parameters: the
    public parameter names are unchanged).

## 1.27.2

- `APICronStoreDB.buildRepositories` returns `List<DBSQLEntityRepository>`
  (was `List<EntityRepository<Object>>`): it can be added to a provider's
  list of `DBSQLEntityRepository` with no cast, and still to a list of
  `EntityRepository` (lists are covariant).

## 1.27.1

- Cron time zones: the full `timezone` database is used
  (`data/latest_all.dart`). The default one (`data/latest.dart`, loaded
  until now) has no links/aliases, so a job with `GMT`, `Europe/Oslo` or
  `Atlantic/Reykjavik` was rejected as an unknown time zone.
  - A database already loaded by the application is kept (it was replaced
    by the smaller default one, breaking the application's lookups of the
    names missing from it). A name not found in it loads the full database
    (a superset: the names already resolved keep resolving) and is tried
    again.

## 1.27.0

Cron: scheduled calls of API routes (`APICronScheduler`), see the README
section "Cron: scheduled routes".

- `APICronJob`: a route called on a 5 fields cron expression
  (`CronExpression`), in an IANA time zone (daylight saving aware).
  - Declared by `@APICron` on a reflected route method, by
    `APIRoot.loadCronJobs()`, or by the `cron.jobs` config (which can also
    override or disable a job of the code by name). An invalid config entry,
    or one for an unknown job, is skipped (logged): the other jobs run.
  - `timeout`, `maxLateness` and `leaseDuration` must be positive, and
    `retry.attempts` at least 1. The time zone is resolved when the scheduler
    starts (a job with an unknown one is skipped).
  - `@APICron('30 23 * * *', ...)` takes a cron expression, and
    `@APICron.at(minute: '30', hour: '23', ...)` the schedule by its fields
    (`minute`, `hour`, `dayOfMonth`, `month`, `dayOfWeek`; default `*`).
    Both accept `name`, `timeZone`, `parameters`, `enabled`, `maxCalls`,
    `attempts`, `timeout`, `maxLateness`, `leaseDuration` and `retry`.
  - Called through `APIRoot.call`, with an internal system authentication
    (`APIAuthentication.system`, passes `APIRouteAuthenticatedRule`), the
    requester source `internal` and the headers `X-Cron-Job`,
    `X-Cron-Scheduled-At`, `X-Cron-Run` and `X-Cron-Attempt`.
  - Continuation: while the response has the header `X-Continuation`
    (`APIResponse.continuation`), the route is called again with the
    parameter `continuation`, up to `maxCalls` per run.
  - Retries (`APICronRetry`): exponential backoff (default 3 attempts: 30s,
    2m), honoring `Retry-After` (capped by `maxDelay`). `UNAUTHORIZED`,
    `BAD_REQUEST` and `NOT_FOUND` are not retried.
  - `timeout`: a slower call is logged, but waited for (a route can't be
    cancelled): never retried or overlapped while running.
- `APICronScheduler`: started when the config `cron.enabled` (or
  `cron: true`) is `true`, once `APIRoot` and its modules are successfully
  initialized (`cronSchedulerReady`); not in auxiliary worker isolates (one
  per process). A `cron` config of another type is ignored (disabled), and
  the scheduler never fails the API initialization. Stopped by
  `APIRoot.close`: a running job stops after its current call (left
  resumable, its lock released; see `waitRunning`), and no other check or
  `runNow` runs until started again.
  - Each occurrence runs once: its run is claimed in the `APICronStore`
    (unique job + scheduled time), also among several instances.
  - A job never runs in parallel: a lock with a lease, renewed while running
    (and considered lost if the lease runs out unrenewed). An interrupted run
    is resumed from its last continuation token by the next check: at once
    after a graceful stop (lock released), or after the lease expires if its
    instance died. A run is only written by its owner while running: an
    instance that lost the lock writes nothing.
  - A run that fails by an error (or a continuation token over 4096
    characters) is marked failed, never left running.
  - The leases use each instance's clock: keep the servers' clocks
    synchronized (NTP).
  - Missed occurrences (servers down): the latest runs once if not older
    than `maxLateness` (default 1 day); older ones are recorded as skipped
    (at most the 100 after the last run, per check).
  - `runNow(job)`, `selectRuns(job)`, and history pruning (`history_days`,
    default 90; never a running run, nor a run still in its job's
    `maxLateness` window, that would run again).
  - Logged by the logger `APICron`.
- `APICronStore`: `APICronStoreMemory` (single instance) and
  `APICronStoreDB` (tables `api_cron_job_run` and `api_cron_job_lock`; add
  `APICronStoreDB.buildRepositories(adapter)` to the repositories of the
  API). `APIRoot.loadCronStore()` uses the DB store when its repositories
  are registered (otherwise the in-memory store, with a warning: single
  instance only).
- `APIModule.cronJobs` and `addCronJob` (a duplicated job name in a module
  is an error; an `@APICron` job is only added with its route). Note: modules with generated
  reflection (`routes.anyFrom(reflection)`) need the reflection code
  regenerated (`build_runner`) to include the new `cronJobs` field.
- New dependency: `timezone`.

## 1.26.0

- Fix: a route method with an `APIRequest` as its only positional parameter
  was always registered as a raw handler, invoked with the `APIRequest` only.
  Its optional and named parameters were never passed: optional ones were
  silently `null` (or their default value), with no error or warning, and a
  required named parameter failed every call (`NoSuchMethodError`).
  - A raw handler is now only a method whose sole parameter is the
    `APIRequest` (see `MethodReflectionExtension.isRawAPIRequestHandler`).
  - A method with an `APIRequest` plus optional or named parameters is routed
    like any other API method: its parameters are resolved from the request
    (parameters, JSON payload, path parts), with the `APIRequest` injected.
    The injected `APIRequest` doesn't consume a path part.
  - Raw handlers without other parameters work as before.
  - Workarounds (such as an extra unused `APICredential` positional
    parameter) are no longer needed, and still work.
  - **Behavior change**: the optional/named parameters of such methods are
    now set from client-controlled request values. Before, the router always
    left them at their defaults. Review any such parameter that was meant to
    be set only by server-side callers.
- Reflected routes: a JSON payload is only treated as a parameters map by the
  method's non-injected parameter names (a payload key matching an
  `APIRequest`, `APICredential` or `APIAuthentication` parameter name is no
  longer counted as a parameter key).

## 1.25.0

Static files: virtual file and directory aliases, defined by `.aliases` files
inside the served directory tree (see the README section
"Static files: `.aliases`").

- `StaticFilesAliases`: a middleware in front of the static files handler.
  It rewrites a request without a physical file to its alias target: exact
  file alias, directory prefix, pattern (`*`, `?`, `**/`) or overlay (`./`).
  - The physical path always wins, so existing paths are served as before.
  - Aliases can chain (max 8 levels, each entry once per chain), and cycles
    are ignored.
  - Patterns are matched without backtracking blow-ups (memoized, no
    `RegExp`).
  - Targets can't escape the `.aliases` directory (`..` and absolute paths
    are rejected), and symlinks follow the existing root containment.
  - A virtual directory without a trailing `/` is redirected with a `302`.
  - `.aliases` files (of existing directories), missing directories and
    resolutions are cached and re-checked every 10s, in bounded caches
    (evicting the oldest entries). A cached resolution costs ~130ns, and a
    path without any applicable alias ~300ns.
  - An aliased file goes through the same pipeline as a physical file
    (response cache, gzip, `Cache-Control`, cross-origin and cookieless
    headers), sharing the physical path's cached response.
- `.aliases` files are never served: they respond `404`. Before, a
  `.aliases` file in a served directory was served like any other file.

## 1.24.1

- Fix: `DBObjectDirectoryAdapter`: `selectAll` and `selectByIDs` read all
  their object files in parallel, so concurrent selects of a large table
  opened thousands of files at once (not a leak, but an unbounded burst),
  failing with `Too many open files` (`errno = 24`) under a low limit (macOS
  default: 256). The reads are now limited by a `FileLimited` semaphore (50),
  in batches of that limit per select.
  - `DBObjectDirectoryAdapter.fileLimited`: the shared semaphore, tunable with
    `setSemaphoreLimit` (`FileLimited` is also exported by
    `bones_api_db_directory.dart`).
  - An object deleted while a select waits to read it is skipped (no
    `existsSync` check before the read: a missing file reads as `null`),
    and concurrent deletes of the same object delete it once (the others
    delete nothing, without an exception).
- `FileLimited.readAsString`: like `File.readAsString`, under the semaphore.
- Fix: `FileLimited`: an operation in flight while `setSemaphoreLimit`
  replaced the semaphore released the new one (raising it above its limit);
  it now releases the semaphore it acquired.

## 1.24.0

Faster entity decoding from JSON, e.g. a module proxy decoding a response
with many entities in the browser. The decoded entities are the same.

- `reflection_factory`: `^2.12.2` → `^2.13.0`, with reflection regenerated:
  constructors called directly with resolved values, map shapes reused, and
  JSON objects no longer copied before decoding.
- `Json.defaultFieldValueResolver`: a `String`, `bool` or `int` value of a
  field of that type is returned without `runtimeType` (costly compiled to
  JavaScript), and `isListEntity` is only checked for an `Iterable`.
- `EntityHandler.createFromMap`: when the values are resolved synchronously,
  the instantiation steps are called directly, without a closure per entity.
- `ClassReflectionEntityHandler.getID`: reads the ID field kept once,
  instead of looking it up by name for each entity.
- Benchmark: `benchmark/db_users/bin/json_decode_benchmark.dart`, decoding
  a JSON list of users (each with an address and 2 roles) as a response of
  `user/list`, by layers and as a module proxy does (`decodeJson` +
  `resolveResponse`). It runs on the VM, and compiled to JavaScript and Wasm.
  A list of 1000 users through the proxy, µs per user:
  - JavaScript (dart2js `-O1 --minify`): 27.4 → 11.8 (−57%).
  - Wasm (dart2wasm `-O2 --minify`): 6.5 → 3.7 (−42%).
  - VM: 7.5 → 3.9 (−48%).

## 1.23.1

- `reflection_factory`: `^2.12.0` → `^2.12.2`, with reflection regenerated
  (2.12.1: fixes a build-time regression of 2.12.0; 2.12.2: faster
  `ClassProxy` generation).

## 1.23.0

- `reflection_factory`: `^2.11.0` → `^2.12.0`, with reflection regenerated:
  its generated constructor `invoker`s call constructors directly instead
  of through `Function.apply`.

- Optimization: `ClassReflectionEntityHandler.instantiateFromMapImpl`
  resolves the values up front, with the same
  `Json.defaultFieldValueResolver` (by each field's type), and calls
  `createInstanceFromMap(valuesResolved: true)`: constructors are called
  straight from the map, without `reflection_factory`'s `MethodInvocation`
  building. The resolver path is used as before when the map has a key that
  isn't a field (e.g. a constructor parameter with another name), when a
  constructor parameter named as a field has another type than the field,
  or when a value doesn't resolve synchronously (or resolves to `null`).
  - Users benchmark (SQLite), alternated with 1.22.0: `user/list` +17–20%,
    `user/byState` +12–18%, `user/byId` +12–15%.

- Fix: `Json.defaultFieldValueResolver` resolves:
  - An `EntityReferenceList<T>` field or parameter from a list of IDs,
    entities or entities maps (as an `EntityReferenceList<T>`). It gave a
    `List`, so instantiating with such a value failed.
  - A `Set<T>` field or parameter from a list or a set (as a `Set<T>`, with
    its elements resolved as a `List<T>`). It gave a `List`.
  - `TypeInfo.toEntityReferenceList`: also from entities in an untyped
    `List` (e.g. `List<dynamic>`).

## 1.22.0

- `DBSQLAdapter.executedSQLsCount`: the number of SQL statements (round
  trips) executed for entity and relationship operations. The shared DB
  tests pin the statements of each operation (insert, `selectByID`,
  `selectByQuery`, `length`, update, `deleteByID`) on every SQL adapter, so
  an optimization or a regression changes them visibly.
  - `benchmark/db_users`: `--repeat N` (the median of N rounds per
    operation, with their range). The users registered by each `register`
    round are removed after it, so every round (and `update`/`remove` after
    it) runs on the same table sizes. The benchmark's `User.create()` no
    longer hashes an empty password for every user loaded, and
    `Address.state` is indexed (`user/byState`).

- Optimization: storing the relationships of a just inserted entity, with
  an ID generated by that insert, no longer runs a `DELETE` of its other
  relationship rows (it has none) on the adapters whose generated IDs are
  never reused (`DBSQLAdapter.generatedIDsHaveNoRelationships`: PostgreSQL,
  MySQL): one statement (round trip) less per relationship field on every
  insert. An insert of a user with an address (2 relationship fields) and
  2 roles: from 9 statements to 6.
  - `TransactionOperationStoreRelationship.newEntity`.
  - The relationship tables bones_api generates delete a deleted entity's
    rows (`ON DELETE CASCADE`). A relationship table without it, on a
    database that can reuse an ID (MySQL before 8.0 resets `AUTO_INCREMENT`
    on restart; a reset PostgreSQL sequence), could give a new entity a
    deleted one's relationship rows: override
    `generatedIDsHaveNoRelationships` as `false` then.
- Optimization: generated relationship tables no longer get an index on the
  source column (`<table>__<source>__idx`): it's the first column of their
  `UNIQUE (source, target)` constraint's index, which already serves
  lookups by it (one index less to update on every write). Existing tables
  keep it; `checkTables` doesn't require it (PostgreSQL resolves an index
  by its first column).
- Optimization: `Transaction` no longer captures a `StackTrace` on every
  commit (it only located an unexpected error): only with asserts enabled
  (debug, tests). `user/count` of the users benchmark: +62% (memory), +32%
  (SQLite).
- Optimization: `SQL.sqlPositional` (SQLite) is computed once per SQL text
  (with the default placeholder), not with a regular expression per
  statement.
- Optimization: `DBPostgreSQLAdapter` resolves the column names of a result
  once for all its rows.
- Optimization: `@pragma('vm:prefer-inline')` on small functions of hot
  paths that a CPU profile showed not inlined: `ZoneField.get` (the
  executing `Transaction`), the row layout match of `createFromMap`, the
  digits of `parseDateTimeISOUTCFast` (a top-level function, not a closure)
  and the common values (`null`, `num`, `String`, `bool`) of the tracking
  copy of an entity's fields. Users benchmark: `byState` (a join, 20 users)
  +3% (SQLite), +1% (memory); the others within their variation.

- **Behavior change**: a SQL select with a `limit` (and no `orderByID`) is
  now ordered by the ID column (`ORDER BY id ... LIMIT n`), as one with an
  `offset` already was: which rows an unordered `LIMIT` returns is
  undefined in SQL (it can change with the query plan), e.g. which row a
  `selectFirstByQuery` returns. Pass `orderByID: false` to opt out. The
  in-memory adapters (`DBSQLMemoryAdapter`, the object adapters,
  `IterableEntityRepository`) keep their rows in insertion order and still
  order only for an `offset`. A `limit` of `0` (no `LIMIT` clause) doesn't
  order.
  - `OrderDirection.resolveOrderByID(orderByID, offset, [limit])`.

- Fix: `DBObjectGCSAdapter`: parallel cache writes over the cache limits
  (`cacheLimit`/`cacheFilesLimit`) started concurrent limit checks, which
  listed and deleted the same files: the second delete threw a
  `PathNotFoundException` in a future nobody awaited (an unhandled error).
  The checks now run one at a time: a call during a check queues one more
  check after it (shared by the calls until then), since the running one
  may have listed the files before that call's write. A cached file already
  removed counts as deleted, and an error of a check (nobody awaits it: e.g.
  the cache directory removed) is logged, not left as an unhandled error.

- Optimization: turning rows (or any `Map`) into entities
  (`EntityHandler.createFromMap`), for every adapter:
  - `resolveFieldsValues` resolves the values into one map, synchronously
    when none of them is a `Future` (no `forEachAsync`, entries and
    intermediate maps per row).
  - The key of each field in a row is matched once per row layout (its
    keys, in order) and reused for the next rows with the same keys,
    instead of per row (with 2 lookup maps built per row).
  - `resolveValueByType` no longer builds a `TypeInfo` of every value: the
    conditions that don't depend on the value are checked first.
  - `parseDateTimeISOUTCFast`: the `DateTime`s `DBSQLiteAdapter` stores
    (`toUtc().toIso8601String()`) are parsed without a regular expression.
  - Users benchmark vs 1.22.0's previous changes: SQLite `list`/`byState`
    (20 users per call) +31%, single-user reads +11–12%; memory `byId`
    +12%.

- Fix: `DBMySQLAdapter`: a `NULL` column of a select with parameters (e.g.
  `selectByQuery(' name == ? ')`) was read as absent, so the entity field
  got its default (e.g. `0`) instead of `null`: `mysql1` leaves it out of a
  row's `fields` in its binary protocol (a statement with parameters). The
  rows are now read from their `values`.
- Fix: `ConditionSQLEncoder.encodeIDCondition`/`encodeIDConditionIN` built
  the ID column from the encoding parameter key, which is renamed (e.g.
  `"param_id"`) when the query has a parameter named like the ID column.

- SQL: the IDs of an ID condition (`#ID == x`, `selectByID`, `selectByIDs`
  and the selects of references) are now parameters (placeholders), not
  values written into the statement: its text is the same for any ID. An
  `IN` list of IDs is padded (repeating its last ID) to `1`, `2`, `4`, `8`
  ... `256`, then multiples of `256` (`ConditionSQLEncoder.idsListPaddedLength`),
  so its text is the same for lists of similar lengths. An ID that is
  already a parameter of the query (`#ID == ?`) keeps it. Not faster by
  itself (users benchmark: within −1.5% and +0.6%): the groundwork for
  reusing statements (prepared statements per connection).
  - `SQLDialect.intParameterTypeSuffix` (PostgreSQL: `:int8`): an integer
    ID parameter is typed, so an ID beyond the column's type matches
    nothing (as a literal did) instead of failing ("out of range").
  - `SQLDialect.maxIDsAsParameters`: an `IN` list padded beyond it is
    written as values. A parameter is only faster when its statement is
    reused, which a long list's length seldom is, and a statement's
    parameters are limited (SQLite: 32766; PostgreSQL: 65535; e.g. a
    `selectByIDs` of 40000 IDs). Measured selecting N rows by ID (reused
    parameters vs values): PostgreSQL `512` (parameters 16–29% faster up
    to ~400 IDs, about even at ~640–768, values faster from ~1024); SQLite
    `1024` (the same cost per ID, ~10–15% less when reused); MySQL `0`, which
    keeps the IDs written as values: `mysql1` runs a statement with
    parameters as prepare + execute (2 round trips, not reused), one
    without as 1. Splitting a list into batches is never faster than
    values (PostgreSQL: a round trip per batch).

- **Behavior change**: prepared statements, reused by SQL text
  (`PreparedStatementsCache`; the least recently used released over
  `preparedStatementsCacheSize`, default `100` per connection). On by
  default; db config `preparedStatements: false` disables them. **Behind
  PgBouncer in transaction pooling mode before 1.21, disable them**: a
  prepared statement's name can then refer, on a shared server connection,
  to another client's statement, which runs instead (silently). `DBSQLAdapter.preparedStatementsInfo`: hits, prepared, evicted and
  stale counters. An invalid `preparedStatementsCacheSize` (`< 1`) passed to
  an adapter's constructor throws an `ArgumentError` there (a config value
  falls back to the default).
  - `DBPostgreSQLAdapter`: per connection. A SQL text is prepared when it
    repeats (preparing costs a round trip; a statement run once doesn't pay
    it), and only outside a transaction (it would be prepared on the
    transaction's session, ending with it); a prepared statement is reused
    also inside the connection's transactions. A stale one (`0A000`: a
    schema change altered its result columns; `26000`) is replaced, and the
    statement run again unprepared (outside a transaction: inside one the
    error aborted it). A cached statement runs only while its session is
    open: on the session of a finished transaction it fails, as an
    unprepared one does, instead of running outside that transaction.
  - `DBSQLiteAdapter`: per database handle, on the first use (no round
    trip); SQLite recompiles a prepared statement after a schema change.
    Released before the handle is closed. A SQL with more than one
    statement is still rejected (`checkNoTail`), not run up to its first.
  - `DBMySQLAdapter`: none (`mysql1` doesn't reuse prepared statements).
  - Users benchmark vs the previous changes: SQLite single-user reads
    +17–19%, writes +13–15%, `list`/`byState` +4–5%; PostgreSQL reads
    +8–12%, writes about the same.

## 1.21.2

- `reflection_factory: ^2.11.0` (requires Dart 3.13.2+): `Json.decode<Map>` /
  `decodeAsync<Map>` with nested JSON lists (previously lazily cast lists that
  threw when read). Reflection code regenerated (only the builder version
  changed).
  - dev: `build_runner: ^2.16.2` (`analyzer` 14, required by it).

- Fix: `DBSQLiteAdapter`: concurrent transactions failed (`no such savepoint`)
  or reverted each other's writes. Every pooled connection shares one native
  handle, so they were nested as `SAVEPOINT`s of a single stack: a `COMMIT`
  also released another transaction's savepoint, and a `ROLLBACK` reverted
  its writes. They now run one at a time (SQLite has a single writer
  anyway); a transaction opened inside another one still nests as a
  `SAVEPOINT`.
- Fix: `DBRelationalEntityRepository.store`/update: an error raised by the
  repository, not by the DB (e.g. a `RecursiveRelationshipLoopError`), left
  its auto-commit transaction open forever, with the operations already
  executed in it never committed or rolled back (holding its connection;
  with SQLite, every later transaction nested inside it). It's now aborted
  (rolled back).
- Fix: the connection pool (`Pool.releaseIntoPool`) checked its size before
  adding the released connection, so it could keep `maxConnections + 1`
  connections.
- Tests: concurrency integration tests (`bones_api_concurrency_*_test.dart`,
  tag `concurrency`): parallel inserts, reads, partial updates (also of the
  same entity), entities with references, connection pool pressure and
  unique conflicts; transactions committed, aborted (an error or `abort()`),
  in parallel, with parallel operations inside, a failing operation, and no
  dirty reads between concurrent transactions. On the SQL memory, SQLite,
  PostgreSQL and MySQL adapters, and the object memory, directory and GCS
  (fake) adapters, each with its documented limitations (e.g. no rollback or
  unique fields on object storage).
  - CI: a new `test_vm (concurrency)` job (its 3 files at once); the workflow
    also runs on PRs to any branch (stacked PRs).

- Fix: `APIRequest.isAuthenticated` was `true` only when the token was
  expired (it is now `true` only when it isn't).
- Fix: `APISecurity.autoValidateAllTokens` never ran (the elapsed time was
  computed backwards, always ≤ 0): the expired tokens are now validated
  (removed) at most every 5 minutes, as intended.
- Fix: `APIToken.fromJson` parsed the `duration` from `issueTime`; it now
  reads `duration` (seconds), defaulting to 3 hours when absent.
- Fix: `APIRequest.pathPartAt` with a negative index (from the end) always
  returned `null`.
- Fix: `parseAPIRequestMethod('options')` returned `null` (a `'optionS'`
  typo).
- Fix: `APIRequest.getHeaderFirstOf`: the case-insensitive match of the
  first key returned a parameter instead of the header.
- Fix: `APIRouteBuilder.from` with an `Iterable` of providers threw a
  `TypeError` (swapped arguments).
- Fix: `DBSQLAdapter.parseConfigLogSQL` with `log: {sql: ...}` parsed the
  `log` `Map` (always `false`) instead of its `sql` value.
- Fix: `DBSQLAdapter.removeSQLsComments` threw a `RangeError` on any
  `/* ... */` comment (now replaced by a space).
- Fix: `EntityReferenceList.toEntityReference` threw a `RangeError` on an
  empty list with entities; `EntityReferenceList.getAt` with an
  `entitiesFetcher` fetched all the IDs (as a nested list) instead of the one
  at `index`.
- Fix: `TransactionOperationTypeExtension.name` threw for
  `selectRelationships`.
- Fix: `APIRepository.delete` ignored its `transaction`.
- Fix: `APIConfig.fromAsync` (`loadAPIConfigFromUri`) of an `http(s)` URL
  discarded the downloaded configuration (and requested the URL with a
  trailing `/`): now it's returned (`null`, or the default, if not found).
- Fix: `APIServer` with `totalWorkers > 1` failed to spawn the workers
  (`object is unsendable - _CustomZone`) when the `APIRoot` was created (or
  initialized) in a `Zone` other than `Zone.root` (e.g. `runZoned`,
  `runZonedGuarded`, a test): `APIRoot.currentAPIRequest` (a `ZoneField`,
  holding its parent `Zone`) is moved out of the instance while it's copied.
  - `APIRoot.prepareForIsolateCopy` / `finishIsolateCopy`: called by
    `APIServer` before and after spawning the workers. In between, the
    `ZoneField` of this `Isolate` is kept out of the instance (in a static
    `Expando`: not copied), and still used by this `Isolate`. Otherwise it's
    an instance field (the fast path), created by the constructor, as before
    (the calls' zones forked from the constructor's `Zone`).
  - `APIRoot.initializeIsolateCopy`: initializes a copy in its `Isolate`
    (its `currentAPIRequest` forked from that `Isolate`'s `Zone`), called by
    an auxiliary `APIServerWorker` before its start (otherwise created when
    first used there).
  - `APIRoot.getCurrentAPIRequest([contextZone])`: the current `APIRequest`
    (or `null`), without creating the `ZoneField`.
  - The `EntityRulesResolver` context provider of an `APIRoot` is registered
    once per `Isolate` (also by a copy with its modules already loaded), and
    not again after `close`.
- Fix: `APIServerResponseCache` wrote a double comma (`,,`) in a cached
  response's `server-timing` header.
- Fix: `AlterTableSQL` with `ifNotExists` cut the column name of an entry
  with leading spaces (`line.substring(11)` over the untrimmed line).
- Fix: `APIConfig.getPath` threw a `RangeError` for a `List` index out of
  range (now `null`).
- Fix: `registerAsDbLogger` of a logger with a dotted (hierarchical) name:
  its records weren't identified as DB logs (`LogRecord.loggerName` is the
  full name).
- Fix: `runTestAPIServer` left the server running on an unknown channel
  command (now stopped, also closing its `APIRoot`, as on `stop`).
- Fix: `checkTables` (SQLite) suggested SQLs that SQLite can't run:
  - `SQLDialect.alterTableAddColumnIfNotExists` (`false` for SQLite): no
    `ADD COLUMN IF NOT EXISTS`.
  - Without `SQLDialect.alterTableAddConstraint`, a missing column's foreign
    key is in the column (`REFERENCES`), and a `UNIQUE` one is a unique
    index (no `ADD CONSTRAINT`).
  - A repeated suggested SQL is listed once.
- Fix: `checkTables` errors with only missing enum `CHECK` constraints or
  values had no description (now `missingEnumConstraints` and
  `missingEnumValues`); `missingCollectionReferenceColumns` also listed the
  non-collection reference fields.
- Fix: `checkDBTables` with a missing table threw a null-check `TypeError`
  (`getRepositoriesSchemes`) instead of reporting `No scheme for repository`.
- Fix: `Transaction`: an error after the first one (e.g. of an operation
  after the abort) was returned as the operation's result (`as R`: a
  `TypeError`, or the error object as the result); now it's rethrown (and
  still added to `extraErrors`).
- Fix: `IterableEntityRepository.ensureReferencesStored` (`store`,
  `ensureStored`) didn't store the entities of `List<Entity>` fields.
- Fix: `EntityHandler.decodeObjectListJson` couldn't decode a list (cast to
  `O`): each element is now resolved as an entity.
- Fix: `DBObjectMemoryAdapter`/`DBObjectDirectoryAdapter` stored an
  `EntityReferenceList` field as the object itself (wrapped in a `List`),
  not its IDs: the entity couldn't be read back.
- Fix: `DBObjectDirectoryAdapter`/`DBObjectGCSAdapter` couldn't store a
  `DateTime`, enum or `Decimal` field (not JSON encodable): now encoded as
  `Json.toJson` (`DBObjectAdapter.toEncodableJson`), and parsed back by the
  entity's handler.
- Fix: `DBObjectDirectoryAdapter`/`DBObjectGCSAdapter`: selecting an entity
  with sub-entities (e.g. a `User`, with its `Address` and `Role`s) never
  completed: the sub-entities' selects (by the operation's `preFinish`), in
  the same transaction, waited for the operation, that waited for them. The
  object adapters (also `DBObjectMemoryAdapter`) now finish an operation
  after its transaction execution (as the SQL adapters).
- Fix: `onStore` never notified the stores of `DBEntityRepository` and
  `DBRelationalEntityRepository` (inserts and updates with changes; an
  unchanged entity isn't stored, nor notified).
- Fix: `APIDBModule`: `select`, `insert`, `update` and `delete` without a
  table (e.g. `/db/select`) threw a `RangeError` (an error response), now
  `notFound`.
- Fix: `EntityHandler.equalsValuesBasic`/`equalsValuesEntity`/
  `equalsValuesEntityMap`: values without an ID (or a resolvable one) were
  equal (`null == null`), e.g. two unrelated non-entity objects, or two
  entities not stored yet: a `null` ID now never matches (as
  `EntityHandler.equalsValues`).
- Fix: `APIServer` always sent the `X-Access-Token` header back, also when
  the client sent the token (the `Authorization` header was checked in the
  response headers, not in the request's).
- Fix: `APIAuthentication.isExpired(now:)` ignored `now`.
- Fix: `DBAdapter.instantiateAdaptor` ignored an `async` instantiator
  (returning a `Future<A?>`, as declared by `DBAdapterInstantiator`), and
  didn't skip an async `null`.
- Fix: `IterableEntityRepository` (e.g. `SetEntityRepository`): re-storing
  an entity with a unique field (`@EntityField.unique()`) threw
  `EntityFieldInvalid(unique)` against itself: the unique values are now
  checked against the other entities (not the same instance or ID).
- Fix: `SetEntityRepository` (`IterableEntityRepository.store`): an entity
  with an ID (an update, or an insert with a defined ID) was only "stored"
  if it was the same instance already stored: an entity with a new ID wasn't
  stored, and another instance with the same ID (an updated copy) didn't
  replace the stored one. `SetEntityRepository.nextID` (`length + 1`) could
  reuse an ID after a remove: now the greatest ID + 1.
- Fix: `DBObjectMemoryAdapter`/`DBObjectDirectoryAdapter`/`DBObjectGCSAdapter`:
  a partial update (`store` of a tracked entity: only its changed fields)
  replaced the stored object with only those fields (the others lost): now
  merged into the stored object.
- Fix: `APITokenStore.storeAPIToken`: a `Map<String, Object>` data became an
  `UnmodifiableMapView<String, Object?>` (not a `Map<String, Object>`): its
  check was after the `Map<String, Object?>` one (that also matches it).
- Removed unreachable code: `LoggerHandler.resolveLogDestiny`'s 2-parameter
  function branches (already `MessageLogger`s), `APIConfig`'s `%var%`
  fallback (the group always matches) and a duplicated
  `DBAdapterException.resolveToString` branch.
- `APIServerWorker._startLetsEncrypt`: removed the unreachable `null`
  directory check (only called with a directory: `canUseLetsEncrypt`); the
  "directory doesn't exist" check (removed after the worker's constructor)
  is now tested.
- Fix: `DBObjectDirectoryAdapter`: a partial update of an object whose file
  can't be parsed (e.g. truncated by a crash in the middle of a write) failed
  (the merge read it): now the update rewrites it (logged).
- `SetEntityRepository`: its entries by ID (a `LinkedHashMap`): `selectByID`,
  `existsID` and `store` look up the ID without a scan
  (`IterableEntityRepository.getStoredByID`), and an updated copy replaces
  the stored entity in its position (`IterableEntityRepository.replace`;
  previously moved to the end of the iteration order).
- Fix: `checkTables` reported a missing unique column's constraint also as a
  missing unique constraint (its `ADD COLUMN` brings it): the suggested SQLs
  had it twice.
- Fix: an error in an operation's `preFinish` (run after its transaction
  execution: e.g. building the entities of a select, or storing the
  relationships of an insert) didn't abort the transaction: the operation
  was never finished, and the transaction never committed nor aborted
  (in an auto-commit transaction, a SQL adapter's connection held). Now
  `DBAdapter.finishOperation` (used by all the adapters) notifies it to the
  transaction (`notifyExecutionError`): aborted, and the error (resolved by
  the adapter) rethrown.
- Docs: the `DBObjectAdapter`s (memory, directory, GCS) don't enforce unique
  fields (`@EntityField.unique()`, `@EntityIndex(unique: true)`): object
  storages (e.g. GCS, S3) are not designed for that (no index over the
  objects' values, nor transactions over multiple objects). Documented in
  `DBObjectAdapter`, each object adapter, `EntityField`/`EntityIndex.unique`
  and the README (new `ObjectAdapter` section).
- Fix: `DBObjectGCSAdapter`: a partial update with an error reading the
  stored object (other than not found: e.g. a timeout or a 5xx response)
  overwrote it with only the changed fields: now the update fails (the
  stored object is kept). A select still handles a read error as not found.
- Tests: `DBObjectGCSAdapter` (with an in-memory fake of the GCS JSON API):
  insert, partial updates, updated copies, read errors, enum/`Decimal`
  fields, deletes, the local cache (limits, `cacheDevelopment`) and
  `fromConfig`; also the shared object adapters tests (without and with a
  cache).
- Fix: `DBObjectGCSAdapter` stored an `EntityReferenceList` field as the
  object itself (wrapped in a `List`), not its IDs (as fixed for the memory
  and directory adapters).
- Fix: `checkTables` (MySQL) suggested SQLs that MySQL can't run:
  - `ADD COLUMN IF NOT EXISTS` (a syntax error, also in the latest MySQL):
    `SQLDialect.alterTableAddColumnIfNotExists` is `false` for MySQL.
  - The table quoted with `"` (`ALTER TABLE "store" ...`: a string in
    MySQL): `AlterTableSQL`/`CreateTableSQL`/`CreateIndexSQL` (`SQLBuilder`)
    now use the dialect's `elementQuote` by default (`"` if it has none).
- Fix: `DBMySQLAdapter.getTableScheme`/`getTableFieldsTypes` threw for a
  table that doesn't exist (`ER_NO_SUCH_TABLE`), instead of `null` (as the
  other adapters).
- `APIDBModule.select`: paginated by default:
  - `defaultSelectLimit` (default: `1000`): the `LIMIT` of a request
    without one (`LIMIT=<n>` in the URL query: a custom one; `LIMIT=0`: no
    limit). `PAGE=<n>` without a `LIMIT` is now a page of
    `defaultSelectLimit` entities.
  - The HTML view has `previous`/`next` page links (keeping the query and
    the `EAGER`/`ORDER` directives), and the `[first - last]` entities shown;
    its JSON link is for the same page (and with the query now URL-encoded).

## 1.21.1

- Tests: line coverage raised from 70.3% to 95.1% (VM suite, including the
  PostgreSQL/MySQL Docker tests), with new `test/bones_api_cov_*_test.dart`
  files (all VM, no Docker):
  - API root, modules, `APIDBModule` routes, `APIRootStarter`.
  - `APIServer` (real HTTP servers on free ports: status branches, static
    files, cache headers, workers), `APIServerResponseCache`, `HTMLDocument`.
  - Entity handlers, repositories, `Transaction`, `EntityReference`/
    `EntityReferenceList`, entity rules, JSON and collection utilities.
  - DB adapters: object memory/directory, SQL memory, SQLite, `checkTables`,
    SQL builders and condition encoders.
  - Security, authentication, logging, config, platform and extensions.

## 1.21.0

- `checkTables`: duplicated indexes and `CHECK` constraints in a table are
  warned (never an error), with suggested SQLs to drop them:
  - Indexes over the same columns (in the same order, any names) and of the
    same kind (an index of another method, operator class, order or with
    `INCLUDE` columns isn't a duplicate), also a plain index over the
    columns of a unique/primary key one. Kept: the primary key (the
    introspected one, whatever its name; or a SQLite `sqlite_autoindex_*`),
    else a unique one (the default name, `<table>__<columns>__unique`,
    first), else the default name (`<table>__<columns>__idx`), else the
    first by name. `DROP INDEX IF EXISTS` (MySQL: `DROP INDEX ... ON
    table`); a unique one also `ALTER TABLE ... DROP CONSTRAINT IF EXISTS`
    (a constraint's index), noting that it fails if a foreign key references
    it. MySQL `SERIAL`'s unique index (with `PRIMARY KEY`, of the generated
    `CREATE TABLE`) isn't reported.
  - Enum `CHECK` constraints over the same column (PostgreSQL), with the
    same values or not (an old enum `CHECK` never dropped still restricts
    the writes). Kept: the one with exactly the entity's enum values, else
    one with all of them (and others), else a default name
    (`<table>_<column>_check`, or `<table>_<column>__check` of the
    `checkTables` suggestion), else the first by name; if none has the
    entity's values, the suggestion says to review it. The column's field
    is the one `checkTables` maps to it.
  - Missing enum values: only reported if no `CHECK` over the column has
    all of them (an old duplicated `CHECK` is warned, not an error).
  - `DBSQLAdapter.tablesDuplicates` (of the last `checkDBTables`, by table)
    and `findTableDuplicates(scheme, entityHandler:)`: `TableDuplicates`
    (`indexes`, `checkConstraints`: each group with the one kept first;
    `dropSQLs`).
  - `TableScheme.duplicatedIndexes`, `duplicatedCheckConstraints`,
    `checkConstraints` (the enum `CHECK`s by name, not merged as in
    `constraints`; PostgreSQL: `conname`, only the table visible in the
    search path, as the indexes), `primaryKeyIndex` and `indexesKinds`
    (introspected by the PostgreSQL, MySQL and SQLite adapters).
  - `SQLDialect.dropIndexOnTable` (MySQL);
    `SQLGenerator.generateDropIndexSQL` / `generateDropConstraintSQL`.
  - Tests: per dialect, kept/dropped, the primary key by any name, index
    kinds, default names, foreign key notes, the entity's values (exactly,
    all and others, mapped columns), `checkTables` (warned, not an error);
    integration (SQLite, PostgreSQL, MySQL): the duplicates and the primary
    key introspected, another kind (`DESC`) not reported, an old `CHECK`
    not an error, and the suggested SQLs, run in each DB, drop them.

## 1.20.2

- CI time (the slowest job, Chrome, ~9.7 min; VM ~6 min):
  - The VM tests run as 4 parallel jobs: `unit` (all but the Docker tests, 4
    test files at a time), `postgres` and `mysql` (their test file directly:
    a tag filter loads every file, and the DB files start Docker work while
    loading) and `docker` (the other files' `docker` tests). Each uploads its
    coverage; `codecov.yml` reports after the 4 uploads.
  - The Chrome tests run as 3 parallel jobs, split by test file (the JS
    compilation of each file is most of the time). In a job, one file at a
    time (in parallel, Chrome times out loading test suites).
  - `Time` round-trip tests (all 86.4M times, 32 and 64 bits): compared
    directly, with an `expect` only on a mismatch (an `expect` per time was
    ~5 min of the Chrome job). Still exhaustive.

## 1.20.1

- `Initializable` (review of the 1.20.0 resolver):
  - `checkInitialized()`: back to the pre-1.20.0 default for an instance
    initializing elsewhere: it returns (`allowInProgress` defaults to
    `true`). `allowInProgress: false` throws (unless in a cycle with the
    caller). A cycle it finds is recorded in the caller's
    `cyclicDependencies`; when it throws for an async start, the caller isn't
    left waiting for that instance.
  - A call from a hook (whose future may be discarded, e.g. a constructor
    starting a repository) is a wait only until the hook completes: it no
    longer makes a later request from that instance look like a cycle.
  - An explicit `parent` is a waiter too (with the calling hook): a cycle
    through either is detected.
  - A root caller joining an attempt already in progress (started by
    another instance) makes it drain its dependencies' closure.
  - A new attempt (e.g. a retry after a failure) starts with no
    dependencies (not the failed attempt's).
  - A result of another instance: its listed dependencies that aren't that
    instance's own are waited for too.
  - Initialized: the same result instance for every call (no copy of the
    dependencies per call). The hooks' zones no longer retain completed
    attempts.
- `DBEntityRepository` / `DBSQLEntityRepository`: their dependencies are the
  adapter and the repository adapter, not all the repositories (removing the
  clique of every repository waiting for every other, still present in
  1.20.0).
- Tests: a regression test per fix (8 of them fail on 1.20.0), and the
  repositories' dependencies on the real DB stack (integration).

## 1.20.0

- `Initializable`: a new dependency resolver (the public API is unchanged,
  with additions). Cycles (self-referenced graphs) are resolved
  deterministically by a waits-for graph: a dependency already waiting
  (transitively) for the requester isn't waited for (a cycle), anything else
  is. No delays, timeouts or fabricated results; the framework's waits can't
  deadlock. The framework is described in the library dartdoc.
  - Fixes:
    - A concurrent caller got an OK while the dependencies were still
      initializing (the attempt's future wasn't shared). Now every caller
      gets the attempt's result.
    - After a failure the instance stayed "initializing" forever: a retry
      got an OK (not initialized), and `checkInitialized` passed. Now a
      failed instance is `failed` (and idle), and is initialized again on the
      next call.
    - Timeouts (1 s for cycles, 2 min for a root) turned into OK results,
      and a cycle timeout returned the wrong result; forced cycle breaking
      completed waits with another instance's result, swallowing errors; the
      same parent asking twice got an OK. All gone with the new resolver.
    - Two concurrent roots in a cycle could wait for each other forever.
    - A cycle's outcome depended on timing (1 ms re-checks), dropping
      dependencies still in a cycle.
    - The parents walk restarted its visited set every 5 levels (endless on
      long parent cycles, exponential on dense graphs); list-based
      uniqueness and repeated deep scans (O(N²)–O(N³)).
    - `checkInitialized` ignored a synchronous error, and `executeInitialized`
      lost the original error.
  - Behavior:
    - Errors are results (`ok == false`, with the `error`/`stackTrace`): the
      futures never fail.
    - A fully synchronous cycle now initializes synchronously.
    - A result of another instance (e.g. a repository adapter returning its
      adapter's result) waits only for it (its dependencies are reported,
      not waited for again: no more repository clique).
    - `checkInitialized` throws if the instance is initializing elsewhere
      (not in a cycle with the caller), unless `allowInProgress: true` (used
      by the repository lookups).
  - New: `InitializationResult.cyclic`, `Initializable.cyclicDependencies`
    (the dependencies not waited for, in a cycle), `InitializationStatus`
    `failed`/`error`/`stackTrace`, `InitializationError.cause` /
    `causeStackTrace`, `checkInitialized(allowInProgress:)`.
- Tests: the framework (cycles of every shape, sync/async, concurrent roots
  and callers, errors and retries, `checkInitialized`/`executeInitialized`,
  merged results, zones/waiter attribution, a DB-shaped graph), and the
  initialization of the real providers/adapters/repositories (integration).

## 1.19.3

- `checkTables`:
  - The `StateError` has the suggested SQLs to fix the tables (they were
    only logged).
  - A unique `@EntityIndex` isn't reported missing when the adapter's unique
    indexes are unknown (`TableScheme.uniqueIndexes == null`, e.g. a custom
    adapter): only the indexes known to be missing are.
- Tests:
  - `checkTables` against controlled table schemes (all present, unknown
    indexes/unique indexes, a non-unique index for a unique one, order /
    superset / subset, the primary key, name conflicts, names in use
    elsewhere, legacy columns, not reported twice, field `unique` and its
    fallback to the constraints), and the fix SQLs per dialect.
  - Integration: the suggested SQLs, run in each DB, fix the tables (a
    composite index, a composite and a field unique constraint).
  - Memory adapter: composite unique values (`DateTime`, `null`, update).
  - Lookups: closed repositories, lists/sets of providers, ambiguity,
    `allRepositories` of an adapter.

## 1.19.2

- `EntityRepositoryProvider` / `DBAdapter`: one generic lookup,
  `EntityRepositoryProvider.lookupEntityRepository` (replacing
  `traverseLookup`): the own repositories, then the parent provider, the
  known providers (several candidates resolved) and the global provider.
  `getEntityRepository` / `getEntityRepositoryByType` only say how to search
  locally and how to ask another provider.
  - No static state: the providers already asked are passed down the lookup
    (`traversed`, a new optional named parameter, internal), so a lookup
    started inside another one (e.g. by a provider's initialization) is
    independent of it.
  - A hit in the provider's own repositories allocates nothing.
- Tests: the providers asked per lookup counted (not timed), a hit not going
  past the own repositories, a nested lookup, a self lookup while
  initializing.

## 1.19.1

- `EntityRepositoryProvider` / `DBAdapter`: an `EntityRepository` lookup
  (`getEntityRepository`, `getEntityRepositoryByType`) asks each provider at
  most once. A per-provider "calling" flag only blocked a provider while it
  was on the stack, and the fallback to the global provider (which knows all
  of them) skipped even that, so a miss (a type no provider has) walked every
  order of the open providers: N!, a hang with a dozen of them (e.g. tests
  opening a provider each, or many adapters). Now one set of the providers
  asked per lookup (`EntityRepositoryProvider.traverseLookup`); a provider's
  initialization still runs outside it.
- `allRepositories`: passes the traversed providers on (it restarted them for
  each known provider: endless with providers known to each other).

## 1.19.0

- `@EntityIndex(..., unique: true)`: a composite unique constraint, which
  `@EntityField.unique()` (one field) can't express:
  ```dart
  @EntityIndex(['establishment', 'day'], unique: true)
  class SalesDay extends Entity { ... }
  ```
  - Generated in the `CREATE TABLE` as the single-field ones:
    `CONSTRAINT "sales_day__establishment_day__unique" UNIQUE ("establishment", "day")`.
    Default name: `<table>__<column1>_<column2>__unique`; or `name:`.
  - Not repeated: a unique `@EntityIndex` over a field already
    `@EntityField.unique()` (the same constraint); a non-unique `@EntityIndex`
    over the same columns (served by the unique one). A non-unique index over
    the same columns (e.g. an `indexed` field, a reference) is dropped: the
    constraint's index serves it.
  - `checkTables`: only a unique index over these columns (in this order, any
    name: also a `UNIQUE` constraint's) satisfies it. A missing one is
    reported with `ALTER TABLE ... ADD CONSTRAINT ... UNIQUE` (as in the
    `CREATE TABLE`; SQLite, which can't add a constraint to a table:
    `CREATE UNIQUE INDEX`). A non-unique index with its name: reported as a
    conflict. Not reported twice (as `generateCreateTableSQL`): an
    `@EntityIndex` over the same columns as a missing `unique` field's
    constraint, or as another missing one.
  - Enforced by the memory adapter (`DBSQLMemoryAdapter`), as the SQL
    databases (a `null` value never conflicts).
  - A violation: `EntityFieldInvalid('unique')` with all its fields:
    `fieldsNames` (new) and `fieldName` (`establishment, day`); from SQLite's
    `table.column, table.column`, PostgreSQL's `Key (a, b)=(...)` and MySQL's
    key name (its columns from the loaded table scheme:
    `DBSQLAdapter.loadedIndexColumns`; a single-field one: its column, not
    the key name).
- `checkTables`: `@EntityField.unique()` fields are checked by all the SQL
  adapters (from `TableScheme.uniqueIndexes`; it was PostgreSQL only, from its
  constraints), with the `CREATE TABLE` constraint name
  (`<table>__<column>__unique`, was `<table>_<column>__unique`) and reported
  in the error message (`missingUniqueConstraints`).
- PostgreSQL: a composite `UNIQUE (a, b)` isn't a field's
  `TableUniqueConstraint` (was one for a field named `a, b`).
- `TableScheme.uniqueIndexes` (the names of the unique indexes, also of
  `UNIQUE`/`PRIMARY KEY` constraints) and `hasIndexOn(columns, unique:)`:
  introspected by the PostgreSQL (`indisunique`), MySQL (`Non_unique`) and
  SQLite (`pragma_index_list.unique`) adapters.
- `CreateIndexSQL.unique` (`CREATE UNIQUE INDEX`);
  `SQLGenerator.generateAddUniqueConstraintSQL`;
  `SQLDialect.alterTableAddConstraint` (`false`: SQLite).
- `DBSQLiteAdapter.parseConstraintTableFields`,
  `DBPostgreSQLAdapter.parseUniqueViolationColumns`.

## 1.18.0

- `@EntityIndex`: indexes over one or more fields (composite indexes),
  declared on the entity class, which `@EntityField.indexed()` (one field)
  can't express:
  ```dart
  @EnableReflection()
  @EntityIndex(['establishment', 'creationDate'])
  class OrderClosing extends Entity { ... }
  ```
  - Default name: `<table>__<column1>_<column2>__idx`; or `name:`. A default
    name past the dialect's identifier limit (`SQLDialect.maxIdentifierLength`:
    PostgreSQL 63, MySQL 64) is shortened with a stable hash
    (`<prefix>_<hash>__idx`); a too long `name:` is an `ArgumentError`.
  - Generated with the table (`generateCreateTableSQL` /
    `generateFullCreateTableSQLs`, `generateTables`). An `@EntityIndex` over
    the same columns as another index of the table (e.g. a single field also
    `indexed` or a reference) isn't created twice; the same name over other
    columns is an `ArgumentError`.
  - `checkTables`: an existing table without an index over these columns (in
    this order, any name) is reported (`missingEntityIndexes`), with its
    `CREATE INDEX` SQL. The columns are the table's ones mapped to the fields,
    as for the other checks (e.g. a legacy `creationDate` column). If its name
    is in use (drop it first: `IF NOT EXISTS` would skip it), that's reported
    too: by an index over other columns, an index not usable as it, or
    another table's index or relation (PostgreSQL, SQLite: names unique per
    schema; `DBSQLAdapter.findIndexesNamesInUse`).
  - An unknown, hidden or collection (relationship) field is an
    `ArgumentError`.
  - `EntityHandler.getEntityIndexes()`: the class annotations
    (`ClassReflectionEntityHandler`), or `GenericEntityHandler(entityIndexes:)`.
- `CreateIndexSQL.columns`: an index over several columns (`columns`,
  `isComposite`); `SQLGenerator.resolveEntityIndexColumns` /
  `generateEntityIndexesSQLs`.
- `TableScheme.indexes` (by name, its key columns in order) and `hasIndexOn`:
  introspected by the PostgreSQL (`pg_index`: the table visible in the search
  path, also partitioned tables), MySQL (`SHOW INDEX`) and SQLite
  (`pragma_index_list`/`pragma_index_info`) adapters; `null` when unknown
  (memory). Only usable plain-column indexes: partial, expression/functional,
  (MySQL) prefix and (PostgreSQL) invalid indexes are ignored, and `INCLUDE`
  columns aren't key columns. PostgreSQL before 11 (no `indnkeyatts`) is
  supported; indexes that can't be read are `null`, not a scheme error.
- `DBSQLAdapter.checkDBTables({force})`: checks again on demand (e.g. after a
  migration), reading all the loaded table schemes (also referenced and
  relationship tables), fields types and references again
  (`SchemeProvider.disposeTablesSchemesCaches`; the adapters' references
  cache too). `checkedTables` is `false` until a forced check passes.

## 1.17.1

- `benchmark/db_users`: a Users API benchmark sub-project — an `APIRoot` with
  reflection-wired modules and `Role`/`Address`/`User` entities, measured end
  to end against memory, SQLite or PostgreSQL (`--docker` or an existing
  server), with latency percentiles and a results history (`HISTORY.md`).

- Performance, found and measured with `benchmark/db_users`:
  - Entity tracking: a loaded entity's referenced entities (and lists of
    them) are snapshotted by ID, not by a reflective deep copy. Change
    detection already compared them by ID. SQLite: reads +22%, lists +40%,
    updates +30%.
  - PostgreSQL: the reads of a transaction that hasn't written yet run
    without `BEGIN`/`COMMIT` — a select of an entity with references was
    `BEGIN`, its queries and `COMMIT`. Its first write opens the transaction.
    `DBSQLAdapter.readsOutsideTransaction`, on by default for PostgreSQL
    (`READ COMMITTED`), opt-out with `readsOutsideTransaction: false`.
    Single-entity reads 2x faster.
  - `DBSQLMemoryAdapter`: relationship selects and inserts go through the
    relationship indexes; a delete by ID takes its row by key and resolves
    only it; a relationship delete is narrowed through the index. Reads up
    to 3x, writes up to 7x faster.

- Fixes:
  - `LoggerHandler.root` threw a `LateInitializationError` when it was the
    first logging access.
  - `DBSQLMemoryAdapter`: after a rollback, a relationship restored in its
    table was missing from the relationship index (an index entry is a `Set`
    changed in place, which `MapHistory` can't roll back), so queries through
    the relationship missed it. Its indexes versions snapshot was also never
    refreshed.

- Dependency updates:
  - `reflection_factory`: ^2.10.1 (faster constructor lookup when decoding
    entities: +10–15% on reads)
  - `map_history`: ^1.0.7 (`consolidate` visits only the changed keys: the
    memory adapter's commits no longer scale with the table size)

## 1.17.0

- `APITestConfigDockerDB` (and the PostgreSQL and MySQL configs):
  - `dockerChosenPort`: Docker chooses a free host port for the database
    when the container starts, and it is written to the `port` of the DB
    config. Unlike a port resolved before starting the container, parallel
    test runs can't pick the same one. The container is named
    `<prefix>_<session>_<n>`, so a container left by an interrupted run
    can't take its name.
  - `runOptions`: further `docker run` options for the container
    (`DockerRunOptions`: tmpfs, labels, resources, health check...).
- `APITestConfigDockerPostgreSQL`: `settings` (each `-c key=value`),
  `initdbArgs`, `extraEnvironment`, and `ephemeral` (a throwaway database:
  durability off, data directory in memory).
- `APITestConfigDockerMySQL`: `settings`, `extraEnvironment` and `ephemeral`.

- Dependency updates:
  - `docker_commander`: ^3.1.0

## 1.16.1

- A route parameter typed as an `enum` no longer fails when the value arrives as
  a qualified name (`Currency.brl`), the form an `enum.toString()` produces and
  the one external callers tend to send:

  ```
  type 'String' is not a subtype of type 'Currency?' of 'chargedCurrency'
  ```

  `EnumReflection.from` only read a bare value name, so the qualified form
  parsed to `null`, `APIRouteBuilder.resolveValueByType` fell back to the value
  it was given, and the raw `String` reached `Function.apply`. The bare name
  (`brl`), in any case, already resolved.

- deps: `reflection_factory: ^2.10.0`, which resolves the qualified `enum` name.

## 1.16.0

- Added the `cross_origin` configuration entry, grouping every cross-origin
  response header and splitting it by the kind of response it applies to, the
  same shape the `cache` entry already uses:

  ```yaml
  cross_origin:
    api:
      allow_origin: ''
      allow_methods: 'GET,HEAD,PUT,POST,PATCH,DELETE,OPTIONS'
      allow_headers: 'Content-Type, Access-Control-Allow-Headers, Authorization'
      allow_credentials: true
      expose_headers: 'Content-Length, Content-Type, Last-Modified, X-Access-Token, X-Access-Token-Expiration'
      max_age: 0
      vary_origin: true
    static_files:
      opener_policy: 'same-origin-allow-popups'
      embedder_policy: ''
      resource_policy: ''
  ```

  The split is not cosmetic: `CORS` is set on API responses only, while the
  cross-origin isolation policies are set on static file responses only, and
  the two never meet on the same response.

  Every entry is also a command-line option
  (`--cross-origin-api-max-age`, `--cross-origin-static-files-opener-policy`,
  ...), and an `APICrossOriginConfig` can be passed straight to `APIServer`.
  See `APICORSConfig` and `APICrossOriginPolicies`.

  Until now all of these values were hardcoded in `APIServer.setCORS`, with no
  way to change them short of rewriting the response.

- **Behavior change**: static `text/html` responses are now served with
  `Cross-Origin-Opener-Policy: same-origin-allow-popups`.

  It severs the opener relationship with a cross-origin document that opened
  the page — the isolation of `same-origin` — while still allowing the popups
  the page itself opens to keep a handle back to it. That is what popup-based
  sign-in flows need (`Sign in with Google`, OAuth popups): the popup reports
  its result by calling back into its opener.

  A document served by this server that is itself opened as a *cross-origin*
  popup and calls `window.opener` (an OAuth callback landing page) must now opt
  out with `opener_policy: none`.

  `COOP` and `COEP` are only sent for `text/html`, since they are document
  headers, while `CORP` applies to every static file. `COEP` and `CORP` are
  disabled by default.

- **Behavior change**: API responses are now served with `Vary: Origin`.

  `Access-Control-Allow-Origin` reflects the request `Origin`, and without
  `Vary` a shared cache is free to serve one origin's
  `Access-Control-Allow-Origin` to another. Disable with `vary_origin: false`.

- `allow_origin` accepts an allowlist. When set, the request `Origin` is
  reflected only if it matches, otherwise no `Access-Control-Allow-Origin` is
  sent and the browser blocks the cross-origin read.

  Worth noting for anyone leaving it empty: reflecting any origin together with
  `Access-Control-Allow-Credentials: true` — the behavior before this version,
  and still the default — lets any site make credentialed calls to the API and
  read the responses. The browser only rejects that pairing for a literal `*`.

- `Access-Control-Max-Age` is now available through `max_age`, sent only on
  `OPTIONS` responses, the only ones a browser caches. Defaults to `0`, which
  omits the header.

- Fixed: a `cookieless` server did not apply the cookieless guarantee to static
  file responses.

  `Set-Cookie` was dropped and `X-Cookieless-Server: Blocking all cookies` was
  added by the API response builder, but a static file response is built by the
  `shelf` handler and returned before reaching it. So the header was missing
  from every static file, and nothing enforced the absence of `Set-Cookie`
  there. Both now happen for static files as well, including the non-`2xx`
  responses.

## 1.15.2

- The placeholder pruning added in 1.15.1 no longer runs on every encoded
  condition.

  Rewriting `field == ?` bound to null into `field IS NULL` leaves that
  parameter unreferenced, and 1.15.1 found it by materializing the encoded
  output and scanning it for *every* placeholder. That cost was paid by every
  query, including the overwhelmingly common one that compares nothing against
  null: **~0.30us per encoded condition** (measured on a 3-placeholder
  condition), against the ~0.90us of a whole logged route call after the 1.15.0
  dispatch work.

  Only a placeholder actually rewritten to `IS NULL`/`IS NOT NULL` can become
  unreferenced, so those keys are now recorded as they are written, and a
  condition that compares nothing against null returns immediately — without
  materializing the output or scanning it. The output is materialized lazily
  even then, since a recorded key may still be referenced by another operator.

  No behaviour change: same statements, same bound parameters.

## 1.15.1

- Fixed: a condition comparing a field to `null` **passed as a parameter** was
  encoded as `field = ?` bound to `null`. `= NULL` is never true in SQL, so the
  query returned no rows instead of the rows whose column is null.

  `ConditionSQLEncoder` did turn `=`/`IN` against null into `IS NULL` (and
  `!=`/`NOT IN` into `IS NOT NULL`), but only when the null was written
  straight into the statement. A null arriving as a parameter is encoded as a
  placeholder, whose text never equals `'null'`, so the conversion was skipped.
  Entity queries take the parameter form, which is why it surfaced there:

  ```dart
  // Returned [] with matching rows present; now returns the rows whose
  // `state` is null.
  repository.selectByQuery(' state == ? && active == ? ',
      parameters: {'state': null, 'active': true});
  ```

  The encoder is shared, so this affected every SQL adapter — SQLite,
  PostgreSQL and MySQL alike — and any condition compared against a null
  parameter, including compound ones whose other terms matched.

  Rewriting the comparison also leaves the parameter unmentioned by the
  statement, so it is now dropped once the condition is encoded: PostgreSQL
  rejects a statement carrying variables it does not use. A placeholder still
  referenced by another operator (`field > ?` bound to null) keeps its binding.

  Covered now by the shared adapter test suite, so all three adapters exercise
  it.

- `reflection_factory`: `^2.8.1` → `^2.9.0`.
  - 2.8.1 pinned `dart_style` to the formatter bundled with Dart 3.12, so on
    Dart 3.13 the generated `*.reflection.g.dart` no longer matched this
    package's own `dart format`, making `dart format --set-exit-if-changed` and
    `test/ensure_build_test.dart` mutually exclusive. 2.9.0 tracks the
    formatter the SDK ships.

## 1.15.0

- Faster request dispatch. A logged route call is **~2.9x** faster
  (measured in-process, `APIRoot.call` on a trivial route: 2.76us -> 0.90us).

  - `LoggerHandler` no longer builds the formatted log message when nothing
    would consume it. Every record reaching the root listener was fully
    formatted — timestamp, padded/truncated isolate and logger names, plus a
    `Zone` lookup for the current `APIRequest` id — and then discarded when no
    destination (`logAllTo`/`logErrorTo`/`logDbTo`/console) was configured,
    which is the default. This was ~1us per record, and a route call emits two
    (`CALL>` and `RESPONSE>`).
  - `APIRouteHandler` caches its `CALL>` message and `RESPONSE>` prefix. Both
    are fixed once a route is registered, but were re-interpolated per request
    (including stringifying the declared `parameters` `Map`).
  - `APIRoot._callImpl` no longer copies the path parts list just to read the
    first one.
  - `APIServer.toAPIRequest` no longer copies the query-parameters `Map` a
    second time.

- The `routes` builder now accepts `config:` on `any`/`get`/`post`/`put`/
  `delete`/`patch`/`head`, matching `APIModule.addRoute`. Previously an
  `APIRouteConfig` could only be set through `addRoute`, so per-route logging
  could not be turned off through the usual API:

  ```dart
  routes.get('ping', handler, config: const APIRouteConfig(log: false));
  ```

  Route logging is on by default and costs roughly 4x the rest of a trivial
  dispatch, so this is worth setting on hot routes.

- New `benchmark/` suites, with layered breakdowns so a regression can be
  attributed rather than just observed. See `benchmark/README.md`.

  ```
  dart run benchmark/bones_api_benchmark.dart   # request path
  dart run benchmark/json_benchmark.dart        # JSON request/response
  dart run benchmark/db_benchmark.dart          # DB entity path
  ```

  They record that query parsing is well cached (~300x cheaper than parsing)
  and SQL generation is under a microsecond. JSON encoding already runs close
  to a bare `dart:convert` encode, and request bodies use `dart:convert`
  directly, so no JSON optimization came out of that suite.

- `DBSQLMemoryAdapter` now answers a select by ID with a direct lookup in the
  table `Map`, which is already keyed by ID, instead of scanning it. A miss
  still falls through to the scan, so results are unchanged.

  `selectByID` was O(rows) and is now flat: 7.8us -> 7.1us at 10 rows,
  9.7us -> 7.2us at 50, and 25.3us -> 7.2us at 400. This mostly speeds up the
  test suite and development, since the memory adapter is where those run.

## 1.14.0

- New `DBSQLiteAdapter`: an embedded SQLite DB adapter, backed by the
  [`sqlite3`][sqlite3_pkg] package.

  ```dart
  import 'package:bones_api/bones_api_db_sqlite.dart';

  var adapter = DBSQLiteAdapter('/var/lib/myapp/db.sqlite',
      generateTables: true);

  // Or an in-memory database:
  var memoryAdapter = DBSQLiteAdapter(':memory:', generateTables: true);
  ```

  - Registered as `sqlite`, `sqlite3`, `sql.sqlite` and `sql.sqlite3`, so a
    config block `db: { sqlite: {...} }` resolves it.
  - `fromConfig` accepts `path`/`file`/`database`/`db` for the database file,
    and `memory: true` (or the path `:memory:`) for an in-memory database, plus
    the usual `generateTables`/`checkTables`/`populate`/`log.sql` keys.
    Irrelevant keys (`host`, `port`, `username`, `password`) are accepted and
    ignored, so a config can be pointed at SQLite without being rewritten.
  - **No server and no native library to install**: the `sqlite3` package
    bundles SQLite (3.53.4) through Dart's build hooks.
  - Runs the same entity test-suite as the PostgreSQL and MySQL adapters, and
    needs no `Docker` container to do it. New `APITestConfigSQLite`, exported by
    `package:bones_api/bones_api_test_sqlite.dart`.

  - Notes on the SQLite dialect:
    - An auto-assigning ID is declared `INTEGER PRIMARY KEY AUTOINCREMENT`:
      SQLite has no `SERIAL`/`AUTO_INCREMENT`, only a column declared exactly
      `INTEGER PRIMARY KEY` aliases the `rowid`, and without `AUTOINCREMENT`
      SQLite reuses the ID of a deleted row.
    - `ENUM` is emulated with a `VARCHAR CHECK (col IN (...))` constraint.
    - Since `sqlite3` is a **synchronous** driver, and SQLite allows a single
      writer, the adapter uses one native handle shared by every pooled
      connection: a second handle blocking on a lock would stall the isolate
      holding it, and offers nothing to gain when there is no I/O to overlap.
      Nested transactions use `SAVEPOINT`.

- New `SQLDialect.returningAcceptsTableWildcard` (default `true`, so the
  PostgreSQL/MySQL/memory dialects are unchanged). SQLite rejects the
  table-qualified wildcard that `DELETE ... RETURNING` emits
  (*"RETURNING may not use TABLE.\* wildcards"*) and needs a bare
  `RETURNING *`.

- Fixed `DBObjectDirectoryAdapter` losing objects written just before a read:
  `_saveObject` was `async` and its `Future` was dropped by `doInsert`/
  `doUpdate`, while every reader in the adapter inspects the filesystem
  synchronously. A `store` could therefore return before its object was on
  disk, and `selectAll` would *silently omit* it (a not-yet-written file reads
  back as `null` and was discarded). The write is now synchronous.

- **Breaking**: the minimum Dart SDK is now **3.10.0** (was 3.7.0), required by
  `sqlite3` and its build hooks.

- Dependencies:
  - Added `sqlite3: ^3.5.1`

[sqlite3_pkg]: https://pub.dev/packages/sqlite3

## 1.13.0

- New `EntityPagination.onEvent`: an optional hook notified of what is being
  fetched, for progress reporting and logging.

  ```dart
  var p = userRepository.paginateByQuery(' state == ? ',
      parameters: ['NY'], limit: 20, onEvent: (event) {
    switch (event) {
      case EntityPaginationPageLoading(:var page):
        print('fetching page $page...');
      case EntityPaginationPageLoaded(:var page, :var entriesLength):
        print('page $page: $entriesLength entries');
      case EntityPaginationPageError(:var page, :var error):
        print('page $page failed: $error');
      case EntityPaginationPageSkipped(:var page, :var reason):
        print('page $page not fetched: ${reason.name}');
      case EntityPaginationEnd(:var totalLength):
        print('done: $totalLength entries');
      case EntityPaginationReset(:var discardedPages):
        print('discarded ${discardedPages.length} pages');
    }
  });
  ```

  - Delivered **synchronously**, at the point where it happens and in order, so
    it is also correct for a synchronous `EntityPageLoader` (a `Stream` would
    only deliver in a later microtask, after a sync read already finished).
    To consume it as a stream, forward it: `onEvent: myEventStream.add`.
  - `onEvent` is not `final`, so it can also be attached to an already built
    `EntityPagination`. Only events emitted afterwards are seen.
  - An exception thrown by the listener is reported to the current `Zone` and
    does not break the fetch.
  - Nothing is allocated (not even the fetch timer) while `onEvent` is `null`.

- New `EntityPaginationEvent<O>`, a `sealed` hierarchy so a `switch` over it is
  exhaustive, with `EntityPaginationListener<O>` as the callback type:
  - `EntityPaginationPageLoading`: a fetch is about to start. Emitted once per
    *actual* fetch.
  - `EntityPaginationPageLoaded`: a fetch finished, with the `entries`, the
    `entriesLength`, the `elapsedTime` of the `pageLoader` and `isFinalPage`.
  - `EntityPaginationPageError`: a fetch failed, with the `error`, the
    `stackTrace` and the `elapsedTime`. The error is rethrown to the caller
    right after the event.
  - `EntityPaginationPageSkipped`: a page was served *without* a fetch, with an
    `EntityPaginationSkipReason`: `alreadyLoaded`, `inFlight` (a concurrent
    request shares the fetch) or `knownEmpty` (past the resolved end). Not an
    error — it is what makes a repeated, concurrent or past-the-end read free.
  - `EntityPaginationEnd`: the end was resolved, with the `finalPage` and the
    `totalLength`. Emitted once, immediately after the
    `EntityPaginationPageLoaded` that resolved it — which is not necessarily
    the final page itself, since an empty page can pin the end at its
    predecessor.
  - `EntityPaginationReset`: `reset()` or `refresh()` discarded the loaded
    pages, with the `discardedPages`, the `discardedEntitiesLength` and
    `isRefresh` — `true` while it is the reset of a `refresh()`, which
    re-fetches those pages right after, so a consumer can tell an in-progress
    refresh from a pagination that was simply emptied. Emitted *after* the
    state is cleared, so the pagination already reads as empty and the
    discarded state is on the event.

  Every event but `EntityPaginationReset` is about a page, and is an
  `EntityPaginationPageEvent` (also `sealed`) carrying the `page`.

  Note that concurrent page loads interleave: `getRange` and `refresh` start
  every page at once, so all the fetches are announced before any completes.

- `paginateByQuery`, `paginate` and `paginateAll` gained the optional `onEvent`
  parameter, on `EntitySource`, `EntityRepository` and `APIRepository`, so the
  hook is reachable without building an `EntityPagination` by hand.

- Tests: 15 new cases in `bones_api_entity_pagination_test.dart` (the event
  sequence of a full read, of an exact multiple of the page size, of an empty
  result and of a failure; the 3 skip reasons; the synchronous delivery; a
  listener attached after construction; a throwing listener; and the
  `reset`/`refresh` events).

## 1.12.0

- New `EntityPagination<O>`: a lazily loaded, paginated view over a select,
  for reading a result page by page without knowing its total length upfront.

  ```dart
  var p = userRepository.paginateByQuery(' state == ? ',
      parameters: ['NY'], limit: 20);

  await p.loadNextPage();   // page 1
  p[0];                     // sync, already loaded
  await p.getAt(45);        // loads page 3 on demand, leaving page 2 a gap
  await p.loadAll();        // fills the gaps and resolves the total
  ```

  - Pages are **1-based** (matching the `page` parameter of the `select*`
    methods); entry indexes are **0-based** (matching a Dart `List`). See
    `indexOfPage` / `pageOfIndex`.
  - Pages can be loaded out of order, leaving gaps: `getAt(45)` with a `limit`
    of 20 loads only page 3.
  - Synchronous access (`operator []`, `loadedEntities`) **never fetches**;
    only the `FutureOr` methods (`getAt`, `getPage`, `getRange`,
    `loadNextPage`, `loadPage`, `loadAll`, `stream`) do. `operator []` returns
    `null` for a gap, an unloaded page or an out-of-range index alike; use
    `isPageLoaded` / `isIndexKnownOutOfRange` to tell them apart.
  - It is deliberately **not** a `List` or an `Iterable`: both require a
    `length`, which is exactly what a paginated select can't answer until it
    reaches the end. Use `loadAll` when a complete list is really needed.

  What it knows: `loadedPages`, `loadedPagesLength`, `loadedEntities`,
  `loadedEntitiesLength`, `maxLoadedPage`, `maxLoadedIndex`, `maxKnownPage`,
  `isFinalPageResolved`, `finalPage`, `totalLength`, `isKnownEmpty`,
  and `information()`.

  Since every page except the last holds exactly `limit` entries, identifying
  the final page yields the total even with gaps:
  `totalLength == (finalPage - 1) * limit + entries(finalPage)`.
  The end resolves when a page comes back short, when an empty page has a
  loaded and full predecessor, or when page 1 comes back empty. An empty page
  *without* a loaded predecessor does **not** resolve it — jumping to page 50
  of a 3-page result only proves the end is somewhere before page 50 — but it
  is still recorded, to avoid re-fetching that page or any page after it.

  Concurrent requests for the same page share a single fetch, and a failed
  load is evicted so a retry actually retries.

- New `paginateByQuery`, `paginate` and `paginateAll` on `EntitySource`,
  `EntityRepository` (with `resolutionRules`) and `APIRepository`. They return
  immediately without loading anything. `orderByID` defaults to `true` there,
  rather than following the `offset != null` rule of the `select*` methods:
  a paginated read is only meaningful over a stable order.

- Note: each page is an independent select, without a shared `Transaction`.
  Entries inserted or deleted between two page loads shift the offsets, so a
  page loaded later can repeat or skip entries. This is inherent to
  offset-based pagination; ordering by ID makes it as stable as it can be.

## 1.11.0

- `selectByQuery` and its siblings gained 4 optional parameters, for pagination
  and ordering:
  - `offset`: the return offset.
  - `page`: the 1-based page to return, an ergonomic alternative to `offset`
    that computes it from the page size: `(page - 1) * limit`.
  - `orderByID`: orders the result by the table's ID column, resolved
    automatically from the existing scheme machinery (`TableScheme.idFieldName`
    → `EncodingContext.tableFieldID`, or `EntityHandler.idFieldName`).
  - `orderDirection`: the new `OrderDirection` enum, `ascending` (default) or
    `descending`.

  Semantics:
  - The effective ordering is `orderByID ?? (offset != null)`: a non-null
    `offset` turns the ordering **on** by default, since an offset-based
    pagination needs a stable order to be correct. Pass `orderByID: false` to
    opt out and get a bare `OFFSET`.
  - `orderDirection` is **ignored** while the ordering is not active.
  - `page` is a public convenience resolved to an `offset` at the repository
    layer (see `resolveSelectOffset`); the adapter contract keeps taking only
    `offset`. It throws an `ArgumentError` when combined with an `offset` (two
    spellings of one thing), when there is no positive `limit` to use as the
    page size, or when it is `< 1`. `page: 1` resolves to `offset: 0`, which
    still activates the ordering, so even the first page is stable.
  - All 4 are optional and default to the previous behavior: with them unset the
    generated SQL is character-identical to 1.10.0.

  Added to `EntitySource`/`EntityRepository` (`selectByQuery`,
  `selectFirstByQuery`, `select`, `selectIDsByQuery`, `selectIDsBy`,
  `selectAll`), `APIRepository`, `IterableEntityRepository`
  (`matches`/`all` included), `DBEntityRepository`, `DBRelationalAdapter`/
  `DBRelationalRepositoryAdapter`/`DBRelationalEntityRepository`,
  `DBAdapter.doSelectAll`/`doSelectByIDs`, `DBSQLAdapter.doSelect`/
  `doSelectIDsBy`/`generateSelectSQL`/`generateSelectIDsSQL` and
  `DBSQLRepositoryAdapter.generateSelectSQL`.

- New `OrderDirection` enum (`bones_api_types.dart`), with `sqlKeyword`,
  `parse` and the resolvers `resolve` and `resolveOrderByID` that state the
  semantics above exactly once.

- New `compareEntityIDs` and `applySelectOrderAndPagination`
  (`bones_api_entity.dart`): the shared Dart-side "order by ID → skip → take"
  used by every adapter that can't delegate the ordering to a DB engine.

- New `resolveSelectOffset` (`bones_api_entity.dart`): resolves `page` to an
  `offset`, and states the `page`/`offset`/`limit` validation rules once.

- `SQLDialect`:
  - New `orderBySQL` and `limitOffsetSQL` clause builders, so all the
    dialect-specific `SELECT` tail syntax lives in one place.
  - New `offsetRequiresLimit` and `offsetMaxLimitValue` capabilities. MySQL sets
    `offsetRequiresLimit: true` since it can't parse an `OFFSET` that is not
    preceded by a `LIMIT`; an offset-only select there emits
    `LIMIT 18446744073709551615 OFFSET n`. PostgreSQL and the `generic`
    (in-memory) dialect emit a bare `OFFSET n`.

- `SQL`: new `offset`, `orderByID` and `orderDirection` fields (carried by
  `copy()`), read by `DBSQLMemoryAdapter` to apply the same semantics in Dart.

- `APIDBModule.select` (`/db/select/<table>`): new `LIMIT=<n>`, `OFFSET=<n>`,
  `PAGE=<n>` and `ORDER=asc|desc` query directives
  (see `APIDBModule.selectQueryDirectives`),
  parsed from the query `String` alongside the pre-existing `EAGER=true` and
  stripped before the remainder is parsed as the entity condition query. The
  endpoint no longer selects the whole table and sorts it in Dart — the ordering
  is now resolved by the DB. Its output order is unchanged. An invalid `PAGE`
  becomes an error response rather than an uncaught `ArgumentError`.

- **Behavior change**: `limit` is now honored on the paths that previously
  accepted and silently ignored it — `DBEntityRepository.select`'s
  `ConditionID`/`ConditionIdIN`/`ConditionANY`/`KeyConditionEQ` fast paths,
  `DBAdapter.doSelectAll`/`doSelectByIDs`, and the `DBObjectMemoryAdapter`,
  `DBObjectDirectoryAdapter` and `DBObjectGCSAdapter` adapters. For example,
  `selectAll(limit: 2)` on an object adapter returned *every* row before this
  release; it now returns 2.

- **Source-breaking for external subclasses**: new named parameters were added
  to abstract members (`EntitySource.select`/`selectIDsBy`/`selectAll`,
  `DBAdapter.doSelectAll`/`doSelectByIDs`,
  `DBRelationalAdapter.doSelect`/`doSelectIDsBy`). Dart requires an override to
  accept every named parameter of the supertype, so third-party
  `EntityRepository`/`DBAdapter` implementations must widen their overrides.

- Known limitation: a query over a to-many relationship generates a `JOIN`
  without a `DISTINCT`, so it can return the same entity more than once
  (pre-existing). Paginating such a query is therefore best-effort.

- Tests:
  - New `bones_api_entity_select_order_test.dart` (`OrderDirection`,
    `compareEntityIDs`, `applySelectOrderAndPagination`, `SQLDialect` clause
    builders), `bones_api_entity_db_sql_select_test.dart` (exact generated SQL
    per case + end-to-end paging over the in-memory SQL adapter) and
    `bones_api_db_module_test.dart` (first coverage of `APIDBModule`).
  - `bones_api_entity_db_tests_base.dart`: 3 new tests in the shared adapter
    template, so the generated SQL and real page-by-page reads are asserted for
    the in-memory, PostgreSQL, MySQL, object-memory and object-directory
    adapters. Verified against real PostgreSQL and MySQL containers.

## 1.10.0

- `docker_commander`: `^2.1.8` → `^3.0.0`.
  - Removes `wasm_run` and `flutter_rust_bridge` 1.x from the dependency graph
    (they came in via `docker_commander` → `apollovm`, and were only ever needed
    to *execute* Wasm — which nothing here does).
  - Those packages pinned `shelf_web_socket ^1.0.2` and
    `web_socket_channel ^2.2.0`, so **every** `bones_api` application was locked
    out of a modern shelf/WebSocket stack. That constraint is now gone.
  - `docker_commander`'s own API is unchanged, so this is a minor release: the
    `DockerHost` types exposed by the test utils keep the same shape.

- `petitparser`: `^6.1.0` → `^7.0.2` (required by `apollovm` 2.0.0).
  - `JsonGrammarLexer.token`: `flatten()` takes its message as a named
    parameter in petitparser 7. Same behaviour, new call shape.

## 1.9.32

- Tests:
  - Expanded coverage of `bones_api_utils_collections`:
    - `isEqualsDeep` / `isEqualsListDeep` / `isEqualsIterableDeep` / `isEqualsSetDeep` / `isEqualsMapDeep` (including nested structures, `null`/identity edge cases and custom `valueEquality`).
    - `intersectsIterableDeep`.
    - `deepCopy` / `deepCopyList` / `deepCopySet` / `deepCopyMap` (typed fast paths, `Uint8List`/`Int8List`, and copy independence).
    - `MapAsCacheExtension` (`getCached`, `getCachedNullable`, `getCachedAsync`, `getCachedAsyncNullable`, `getIfCached`, `checkCacheLimit`).
    - `MapOfCachesExtension` (`getMultiCached*`, `isEquivalentContext` wildcard semantics, `equivalentCaches`).
    - `RecordExtension.positionalParametersLength`.
  - Expanded coverage of `Arguments`: case-sensitive keys, trailing single-dash flags, the trailing double-dash error path, `keysAbbreviations` and `toArgumentsList`.

## 1.9.31

- Bug fixes:
  - `ConditionSQLEncoder.valueToParameterValue`: fixed encoding of a `List` of values containing `ConditionParameter`s; each element is now resolved individually instead of passing the whole list to every element.
  - `ConditionEncoder.resolveValueToType`: fixed resolution of a single-element `Iterable` to a primitive type (was a no-op comparison instead of an assignment, leaving the value as a `List`).
  - `MapGetterExtension.matchKeyIgnoreCase`: fixed case-insensitive key matching that always returned `null` (empty loop body); now returns the matching key. Also fixes `setMultiValue(..., ignoreCase: true)`.
  - `Time`: `millisecond`/`microsecond` range validation now correctly rejects `1000` (valid range is `0..999`).
  - `Time._bytesInStringFormat`: fixed the second-byte digit check that was effectively disabled (`length < 2` instead of `length >= 2`).
  - `APISession.isExpired`: now honors the provided `now` argument instead of always using `DateTime.now()`.
  - `APIServerResponseCache` cached entry: `replaceFileStat` no longer compares a variable to itself (`identical(myFileStat, myFileStat)`), so the file stat is correctly replaced.
  - `WeakList.set`: now increments the internal modification counter, consistent with the other mutating methods.

- Tests:
  - Added tests covering the bug fixes above (`Time` range/string parsing, `matchKeyIgnoreCase`/`getIgnoreCase`/`setMultiValue`, `APISession.isExpired`, and `ConditionSQLEncoder`/`ConditionEncoder` value resolution).

## 1.9.30

- `APIRootStarter`:
  - `start`:
    - Added logging of severe errors when `apiRoot.ensureInitialized()` returns a failure with an error.
 
- Project template:
  - `update_project_template.sh`:
    - Updated `project_template prepare` command to exclude IDE module files matching `^\w+\.iml$` from the template archive.

- Dependencies:
  - Updated `build_runner` to ^2.15.0.
  - Updated `test` to ^1.31.1.
  - Updated `vm_service` to ^15.2.0.

## 1.9.29

- `ConditionID`:
  - Added method `resolveIDValue` to resolve the ID value from parameters or `ConditionParameter`.

- `DBEntityRepository`:
  - Updated `selectIDsBy` and `_selectByID` to use `ConditionID.resolveIDValue` for ID resolution.
  - `select`:
    - Added optimization for `KeyConditionEQ` matcher with a single key matching the entity ID field.
    - When matched, uses `_selectByID` to fetch the entity by ID and returns a single-element list or empty list accordingly.

- `DBObjectDirectoryAdapter`:
  - Updated `_doCountImpl` and `_doDeleteImpl` to use `ConditionID.resolveIDValue` for ID resolution.
  - Updated public methods to pass combined parameters (`parameters ?? namedParameters`) to internal implementations.

- `DBObjectGCSAdapter`:
  - Updated `_doCountImpl` and `_doDeleteImpl` to use `ConditionID.resolveIDValue` for ID resolution.
  - Updated public methods to pass combined parameters (`parameters ?? namedParameters`) to internal implementations.

- `DBObjectMemoryAdapter`:
  - Updated `_doCountImpl` and `_doDeleteImpl` to use `ConditionID.resolveIDValue` for ID resolution.
  - Updated public methods to pass combined parameters (`parameters ?? namedParameters`) to internal implementations.

- Dependency updates:
  - `vm_service`: ^15.0.2 → ^15.1.0

## 1.9.28

- `SQLGenerator`:
  - Fixed `referenceTable` and `referenceColumn` assignment in unique constraint SQL entries to allow nullable references.
  - Updated unique and enum constraint names in `generateAddUniqueConstraintAlterTableSQL` and `generateAddEnumConstraintAlterTableSQL` to use normalized column names with double underscores for consistency.

- Dependency updates:
  - `async_extension`: ^1.2.22
  - `reflection_factory`: ^2.7.5
  - `swiss_knife`: ^3.3.14
  - `meta`: ^1.18.2
  - `hotreloader`: ^4.4.0
  - `googleapis_auth`: ^2.3.0
  - `build_runner`: ^2.13.1
  - `test`: ^1.31.0

## 1.9.27

- Added `bones_api_utils_fast_checksum.dart`:
  - Provides functions `getAdler32Uint8List`, `getAdler32Hex`, `getCrc32Uint8List`, and `getCrc32Hex` for Adler-32 and CRC-32 checksums as byte arrays and hex strings.
  - Implements internal helpers for big-endian byte conversion and hex encoding.
  - Exports `getAdler32` and `getCrc32` from `archive` package for checksum calculation.

- `WeakEtag` class (`bones_api_base.dart`):
  - Updated `WeakEtag.adler32` and `WeakEtag.crc32` factories to use `getAdler32Hex` and `getCrc32Hex` from `bones_api_utils_fast_checksum.dart` instead of deprecated `Adler32` and `Crc32` classes.

- `bones_api.dart`:
  - Exported new `bones_api_utils_fast_checksum.dart` utility.

- Dependencies:
  - Updated `async_extension` from ^1.2.20 to ^1.2.21.
  - Updated `swiss_knife` from ^3.3.3 to ^3.3.5.
  - Updated `archive` from ^4.0.7 to ^4.0.9.
  - Updated `build_runner` from ^2.10.5 to ^2.11.1.
  - docker_commander: ^2.1.8

## 1.9.26

- `Initializable` mixin:
  - `ensureInitialized`: added `onError` handler to `then` call to route errors to `_onInitializationError`.
  - `executeInitializedCallback`:
    - Added `onError` handler to `then` call on async initialization result to throw `InitializationError` with stack trace.
  - `_FutureExtension`:
    - `toCompleter`: added `onError` handler to `then` to complete completer with error and stack trace if not completed.

## 1.9.25

- `TableFieldReference`:
  - Added nullable field `indexName` to represent the name of the index if one exists.

- Added new class `TableRelationshipReferenceEntityTyped` extending `TableRelationshipReference`:
  - Adds `sourceFieldEntityType` and `targetFieldEntityType` fields of type `TypeInfo`.
  - Provides `copyWithEntityTypes` method to create typed copies.

- `TableRelationshipReference`:
  - Added nullable fields `sourceRelationshipFieldIndex` and `targetRelationshipFieldIndex`.
  - Added `copyWithEntityTypes` method returning `TableRelationshipReferenceEntityTyped`.

- `EntityHandler`:
  - Added `getFieldsListEntityTypes` method to return a map of fields that are list entities or references with their `TypeInfo`.

- `SQLDialect`:
  - Added `foreignKeyCreatesImplicitIndex` boolean flag with default `true`.
  - Added field `createIndexIfNotExists` to indicate support for `IF NOT EXISTS` in `CREATE INDEX` (default `true`).

- `CreateIndexSQL`:
  - Updated `buildSQL` method to conditionally include `IF NOT EXISTS` only if dialect supports it.

- `DBPostgreSQLAdapter`:
  - Added `foreignKeyCreatesImplicitIndex` flag to PostgreSQL dialect set to `false`.
  - Updated `_findAllTableFieldsReferences` query to include foreign key index name (`fk_index_name`) by joining with `pg_index` and `pg_class`.
  - Populated `indexName` in `TableFieldReference` instances from query result.
  - Updated relationship references to include `sourceRelationshipFieldIndex` and `targetRelationshipFieldIndex` from `indexName`.

- `DBMySQLAdapter`:
  - Set `createIndexIfNotExists` to `false` in MySQL dialect capabilities.

- `DBSQLAdapter`:
  - `parseConfigDBGenerateTablesAndCheckTables`: changed return type from `List<bool>` to a record with named fields `(generateTables, checkTables)`.
  - `extractTableSQLs`: updated regex to also match `CREATE INDEX` statements in addition to `CREATE` and `ALTER TABLE`.
  - `_populateTablesFromSQLsImpl`: fixed error handling for `CREATE INDEX` statements when the SQL dialect does not support `IF NOT EXISTS`.
    - Now logs a warning and ignores the error instead of throwing.
  - Added detection of missing foreign key indexes when dialect does not create implicit indexes.
  - Added detection of missing relationship reference indexes for collection reference fields.
  - Updated error reporting and logging to include missing reference indexes and relationship reference indexes.
  - Updated `_checkDBTableSchemeReferenceField` to return `TableRelationshipReferenceEntityTyped` with entity types.
  - Added generation of missing reference indexes and missing relationship reference indexes SQL statements.
  - Updated `_DBTableCheck` class:
    - Added fields `missingReferenceIndexes` and `missingRelationshipReferenceIndexes`.
    - Added methods to generate missing reference indexes and relationship reference indexes SQL.
  - Added `_DBRelationshipTableColumn` subclass of `_DBTableColumn` to represent relationship table columns with relationship table name.
  - Updated SQL generation to create indexes for foreign keys if dialect does not create implicit indexes:
    - Added index creation after foreign key constraints in `generateAddColumnAlterTableSQL`.
    - Added index creation for relationship table foreign keys in relationship table creation SQL.

- Dependency updates:
  - `async_extension`: ^1.2.19 → ^1.2.20
  - `meta`: ^1.18.0 → ^1.18.1

## 1.9.24

- `GZipSink`:
  - Added override for `addSlice` to handle partial chunk addition and update `_inputLength` accordingly.
  - Optimized `addSlice` to call `_gzipSink.close()` when `isLast` is true and full chunk is added.

- `BytesSink`:
  - Updated `addSlice` to use new `addPart` method for partial chunk addition.

- `BytesBuffer`:
  - Added `addPart` method to add a slice of bytes from a given offset and length, resizing buffer if needed.
  - Refactored `add` method to delegate to `addPart`.
  - Improved buffer range setting to support offset and length parameters in `addPart`.

- async_extension: ^1.2.18 -> ^1.2.19

## 1.9.23

- `DBPostgreSQLAdapter`:
  - `mapDataTypeToDartType`: added support for PostgreSQL types `smallint` and `smallserial` mapping to `int`.

## 1.9.22

- `Initializable` mixin:
  - Added calls to `_forceLogFlushMessages()` before throwing `InitializationError` in:
    - `_checkDependency`
    - `_setInitializedDependenciesCompleters`
    - `_onInitializationError`
    - `_checkAllDependenciesOk`
    - `_finalizeInitialization`
    - `checkInitialized`
    - `executeInitialized`

- Logging:
  - Added `_forceLogFlushMessages()` function to call `logging.Logger.root.forceFlushMessages()`.
  - `Logger` extension:
    - Added `forceFlushMessages()` method to invoke `LoggerHandler.forceFlushMessages()`.
  - `LoggerHandler` abstract class:
    - Added `forceFlushMessages()` method.
  - `LoggerHandlerGeneric` implementation:
    - Implemented `forceFlushMessages()` returning `false`.
  - `LoggerHandlerIO` implementation:
    - Implemented `forceFlushMessages()` to flush the print message queue immediately if not empty.

## 1.9.21

- `EntityHandler`:
  - Updated all `Map.unmodifiable` usages to explicitly specify type arguments, e.g. `Map<String, TypeInfo>.unmodifiable`.
  - Updated methods including `fieldsWithEntityReference`, `fieldsWithEntityReferenceList`, `fieldsEntityAnnotations`, `fieldsWithType`, `getFieldsTypes`, `getFieldsEnumTypes`, `getFieldsEntityTypes`, and `constructors` to use typed unmodifiable maps.
  - Improved type safety in map constructions by adding explicit generic parameters.

- Dependency updates:
  - `meta`: ^1.18.0

## 1.9.20

- `ConditionSQLEncoder`:
  - `keyToSQL`: added check to throw `ConditionEncodingError` if `keys` is empty.
  - Refactored `keyFieldReferenceToSQL` to recursively resolve multi-level key references by walking keys and resolving intermediate tables and relationships.
  - Added helper methods `_resolveReferenceField` and `_resolveFinalField` to modularize reference resolution logic.

- `DBSQLAdapter`:
  - Introduced `_JoinEntry` typedef to represent SQL JOIN fragments with explicit alias dependencies (`defs` and `refs`).
  - Added local extension methods on `List<_JoinEntry>` to perform dependency-aware sorting of JOINs ensuring referenced aliases are resolved before use.
  - Refactored JOIN construction logic in SQL query building to:
    - Collect JOINs as `_JoinEntry` with defined and referenced aliases.
    - Sort JOINs by alias dependencies before concatenation.
    - Log a warning if not all JOIN references could be resolved.
  - This improves correctness and ordering of JOIN clauses in generated SQL.

- Dependencies:
  - Updated `async_extension` from ^1.2.17 to ^1.2.18.
  - Updated `build_runner` from ^2.10.4 to ^2.10.5.

## 1.9.19

- Dependency updates:
  - Updated `reflection_factory` dependency from `^2.7.2` to `^2.7.3`.

## 1.9.18

- `DBAdapter`:
  - Improved error messages in instantiation methods to include a list of instantiator function keys.

- Dependencies:
  - Updated `async_extension` from ^1.2.15 to ^1.2.17.
  - Updated `test` from ^1.28.0 to ^1.29.0.

## 1.9.17

- `APIServer`:
  - `_resolvePayloadFromString`: Improved JSON payload parsing:
    - Trim input before decoding.
    - Return `null` for empty bodies.
    - Catch decode errors and log them without throwing.

- statistics: ^1.2.1

## 1.9.16

- New `FileLimited`: expose `Fili` limit handling.

- `FileLimitExtension`: use `FileLimited.global`.

- `APIServerResponseCache`:
  - Use a local `_fileLimited` for file operations.
  - Optimize `File` operations to prioritize async and limited operations.

- shelf_letsencrypt: ^2.0.3

- build_runner: ^2.10.4
- test: ^1.28.0

## 1.9.15

- `FileLimitExtension`:
  - Added `statLimited`, `deleteLimited`.

- `DBObjectGCSAdapter`:
    - Replaced direct file operations with the new limited I/O methods:
        - `deleteLimited()` instead of `delete()`
        - `statLimited()` instead of `stat()`
    - Improves concurrency control and prevents `Too many open files` errors during cache cleanup and maintenance...

## 1.9.14

- `FileLimitExtension`:
    - Added `readAsBytesLimited()` and `writeAsBytesLimited()` methods to
      safely limit concurrent file I/O operations and prevent `Too many open files` errors.

- `DBObjectGCSAdapter`:
    - Replaced direct file reads with the new
      `FileLimitExtension.readAsBytesLimited()` to control concurrent I/O and prevent
      `Too many open files` errors during cache access.

- async_locks: ^4.0.2

- build_runner: ^2.10.2
- test: ^1.27.0

## 1.9.13

- `DBObjectGCSAdapter`:
  - `_checkCacheDirectoryLimit`:
    - Improve logging.
    - Fix calculation of needed deleting and extra 20%.

## 1.9.12

- `DBObjectGCSAdapter`:
  - Added properties: `cacheDevelopment`, `cacheFilesLimit`, `cacheCheckMaxSkips` and `cacheCheckTimeout`.
  - Auto-created `cacheDirectory` on `cacheDevelopment`.
  - `_checkCacheDirectoryLimit`:
    - Optimize and also use `cacheFilesLimit`.
    - Log check time.

- `DBObjectDirectoryAdapter`:
  - Added property `development`.
  - Auto-created `directory` on `development`.

- reflection_factory: ^2.7.2
- postgres: ^3.5.9
- crypto: ^3.0.7
- http: ^1.6.0
- _discoveryapis_commons: ^1.0.7

- build_runner: ^2.10.1

## 1.9.11

- `EntityHandler`:
  - `resolveFieldsValues`: when resolving an `EntityReference` and the value can't be resolved, pass the ID to the EntityReference.
  - `resolveValueByType`: optimize for null `value`.

- `LoggerHandler`:
  - `_buildMsg`: handle long debugName starting with  `test_suite:`.

- `ClassProxyListener`:
  - `onCall`: On response error, throw an exception using `response.stackTrace` when available.

## 1.9.10

- `DBEntityRepository`:
  - Optimize `resolveEntities`.

- build_runner: ^2.7.1

## 1.9.9

- `APISecurity`:
  - Added `notifyAPITokenInfoChange`, `disposeAuthenticationPermission`, `disposeAuthenticationDataAndPermission`.

- `APITokenStore`:
  - Added `removeTokenPermissions`, `removeTokenDataAndPermissions`.

- `APIRequest`:
  - Add `APIRequest` and `getPayloadParameterIgnoreCase`.

## 1.9.8

- sdk: '>=3.7.0 <4.0.0'

- reflection_factory: ^2.6.0
- collection: ^1.19.1
- mime: ^2.0.0
- http: ^1.5.0

- build_runner: ^2.7.0

- Comment: `dependency_validator: ^4.1.3`.

## 1.9.7

- `EntityAccessRules`: added `totalRules`.

- `APIModule`:
  - Added `addRouteHandler`.

- `APIRouteBuilder`:
    - Added `addRouteHandler`.
    - `apiMethod`: optimize the built `routeHandler`.

- Now `APIRouteHandler` is abstract:
  - Removed field `function`.
  - Public implementation `APIRouteHandlerFunction`.

- `MethodReflectionExtension`:
  - `returnsAPIResponse`: do not accept `dynamic`.

- `APIServer`:
  - Improve error logging when start fails.

- reflection_factory: ^2.5.3

## 1.9.6

- `APIServer`:
  - `_defineGZipEncodedHeaders`:
    - Fix `serverTimingEntryName` default value from `obj->json->gzip` to `obj-json-gzip`.

## 1.9.5

- `APIServer`:
  - `_resolveBodyImpl`:
    - Log errors while encoding payload to JSON.
    - Catch `OutOfMemoryError` and log.
    - Return `apiResponse.asError` on errors.
  - `_jsonEncodePayload`:
    - Now uses `AutoGZipSink` and `Json.encodeToSink` to stream JSON encoding with automatic GZip compression based on output size.

- Added `AutoGZipSink`, `GZipSink` and `BytesSink` and `BytesBuffer`.

- `Json`:
  - Added `encodeToSink`.

- reflection_factory: ^2.5.2
- swiss_knife: ^3.3.3

- test: ^1.26.3

## 1.9.4

- Main updates (see `v1.9.4-beta.*` for more):
  - `APIServerConfig`:
    - `defaultStaticFilesCacheControl`: removed `must-revalidate` (conflicts with `stale-while-revalidate`).
    - Added `longLivedStaticFilesCacheControl` and `longLivedStaticFilesCached`
      - Default values are for PWA bootstrap files: `/`, `/index.html`, `styles.css`, `/pwa_sw.js`
    - Constructor:
      - Improved parameters that can be passed through `apiConfig`:

  - `CacheControl`:
    - Removed `mustRevalidate` from the default `directives` (conflicts with `staleWhileRevalidate`).

- coverage: ^1.15.0

## 1.9.4-beta.3

- `APIServerConfig`:
  - Fix `normalizeHeaderValue` resolution when using `apiConfig`.

## 1.9.4-beta.2

- `APIServerConfig`:
  - `defaultLongLivedStaticFilesCacheControl`: changed `max-age` from 86400 (1 day) to 3600 (1 hour).
  - Constructor:
    - Improved parameters that can be passed through `apiConfig`:
      - `cookieless`, `useSessionID`.
      - `maxPayloadLength`, `decompressPayload`.
      - `apiCacheControl`, `staticFilesCacheControl`.
      - `longLivedStaticFilesCacheControl`, `longLivedStaticFilesCached`.

## 1.9.4-beta.1

- `CacheControl`:
  - Removed `mustRevalidate` from the default `directives` (conflicts with `staleWhileRevalidate`).

- `APIServerConfig`:
  - `defaultStaticFilesCacheControl`: removed `must-revalidate` (conflicts with `stale-while-revalidate`).
  - Added `longLivedStaticFilesCacheControl` and `longLivedStaticFilesCached`
    - Default values are for PWA bootstrap files: `/`, `/index.html`, `styles.css`, `/pwa_sw.js`

- `APIServerResponseCache`:
  - Improve headers of cached responses:
    - Added `Cache-Control` and `Server`.
    - Added `Last-Modified` on 304 responses.

## 1.9.3

- `DBPostgreSQLAdapter`:
  - Upgrade to `postgres` API v3.
  - Allow SSL connections.

- `DBEntityRepositoryProvider`: check for duplicated repositories.

- `APIServerConfig`, `APIServerWorker`, `APIServer`:
  - Add `maxPayloadLength` and `decompressPayload` options for request handling.

- `APIServer`:
  - `_loadPayloadBytes`:
    - Added support for compressed payload in gzip and deflate.
    - Added `_decodePayloadGzip` to handled GZip decompression and check the decompressed size in header before decompression.

- `Time.parse`: accept format `Time(hh:mm:ss.sss)`

- Fix SQL column generation type if min/max is defined for the field.

- postgres: ^3.5.6

## 1.9.3-beta.11

- `DBEntityRepositoryProvider`:
  - Added `_checkDuplicatedRepositories`: check for duplicated repositores, by `Type` and `name`.

- `Initializable`:
  - `_doInitializationImpl`: add extra timeout when new parents are added.

## 1.9.3-beta.10

- `DBMySQLAdapter`, `DBPostgreSQLAdapter`:
  - `typeToSQLType`: fix for `int`/`BigInt` ID (`isID: true`).

## 1.9.3-beta.9

- `DBMySQLAdapter`:
  - `typeToSQLType`:
    - Fix for `int`: use `entityFieldAnnotations` min/max to define SQL type (`TINYINT`,`SMALLINT`,`MEDIUMINT`,`INT`,`BIGINT`).
    - Fix for `BigInt` and `DynamicInt`: `DECIMAL(65, 0)`

- `DBPostgreSQLAdapter`:
  - `typeToSQLType`:
    - Fix `int`: use `entityFieldAnnotations` min/max to define SQL type (`SMALLINT`,`INT`,`BIGINT`).
    - Fix for `BigInt` and `DynamicInt`: `NUMERIC`

## 1.9.3-beta.8

- `APIServerConfig`, `APIServerWorker`, `APIServer`:
  - Add `maxPayloadLength` and `decompressPayload` options for request handling.

- `APIServer`:
  - `_loadPayloadBytes`:
    - Added support for compressed payload in gzip and deflate.
    - Added `_decodePayloadGzip` to handled GZip decompression and check the decompressed size in header before decompression. 

## 1.9.3-beta.7

- `GenericEntityHandler`, `ClassReflectionEntityHandler`:
  - `getFieldType`: if the field doesn't have a setter do not use cached fields types.

- meta: ^1.17.0
- gcloud: ^0.8.19
- http: ^1.4.0
- googleapis_auth: ^2.0.0

- test: ^1.26.2
- coverage: ^1.14.1
- vm_service: ^15.0.2

## 1.9.3-beta.6

- `TypeInfoEntityExtension`, `TypeReflectionEntityExtension`:
  - `entityType`: also handle `List<E>`, returning the `List` generic type (`E`).

- `TypeInfoEntityExtension`:
  - Added `toCastedList`.

- `DBSQLAdapter`:
  - `_checkDBTableScheme`:
    - Separate references and collection references in `referenceFields` and `collectionReferenceFields`. 
  - `_DBTableCheck`: added field `missingCollectionReferenceColumns`.

- `EntityHandler`:
  - `resolveFieldsValues`: ensure that `List<E>` fields are casted to the list, using `entityType.toCastedList(val)`.

- New `InitializationError`.
 
- `Initializable`: better handling of errors of dependencies while initializing.

- async_extension: ^1.2.15
- args: ^2.7.0
- postgres: ^3.5.6
- archive: ^4.0.7

- coverage: ^1.12.0

## 1.9.3-beta.5

- `DBPostgreSQLAdapter`:

- `PostgreSQLConnectionWrapper`:
  - Remove field `_endpoint`.
  - Added fields `username`, `host`, `port`, `database`, `secure`.
  - `connectionURL`: appended query string with `sslmode`.

## 1.9.3-beta.4

- `DBPostgreSQLAdapter`:
  - `_connectSSLImpl`, `_connectNoSSLImpl`: simplify error handling.

## 1.9.3-beta.3

- New `DBAdapterConnectivity`.

- `DBAdapter`:
  - Added field `connectivity`.

- `DBPostgreSQLAdapter`:
  - Remove filed `onlySecureConnections`.
  - Added support to `connectivity` field.

## 1.9.3-beta.2

- New `DBAdapterCapabilityConnectivity`.

- `DBAdapterCapability`:
  - Added field `connectivity`.

- `DBPostgreSQLAdapter`:
  - Added field `onlySecureConnections`.

- dependency_validator: ^4.1.3

## 1.9.3-beta.1

- `DBPostgreSQLAdapter`:
  - Upgrade to `postgres` API v3.
  - Allow SSL connections.

- `Time.parse`: accept format `Time(hh:mm:ss.sss)`

- postgres: ^3.5.4
- project_template: ^1.1.1
- archive: ^4.0.4

## 1.9.2

- `FieldsFromMap`:
  - `resolveFiledName`: improve field matching. 

- `EntityHandler`
  - `getFieldType`: added parameter `resolveFiledName: false`.
  - Optimize field and types resolution.

- `GenericEntityHandler`, `ClassReflectionEntityHandler`:
  - Optimize field and types resolution.

## 1.9.1

- async_events: ^1.3.0
- reflection_factory: ^2.5.1
- web: ^1.1.1

## 1.9.0

- `APIPlatformBrowser`:
  - Change use of `dart:html` (deprecated) to package `web`.

- `Json`:
  - `defaultFieldValueResolver`: optimize primitives parsing (String, bool, int, double, num) .
  - Added `dumpRuntimeTypes`.

- sdk: '>=3.6.0 <4.0.0'

- reflection_factory: ^2.5.0
- statistics: ^1.2.0
- swiss_knife: ^3.3.0
- yaml_writer: ^2.1.0
- mercury_client: ^2.3.0
- resource_portable: ^3.1.2
- collection: ^1.19.0
- web: ^1.1.0

## 1.8.7

- reflection_factory: ^2.4.10
- petitparser: ^6.1.0
- hotreloader: ^4.3.0
- stream_channel: ^2.1.4
- http: ^1.3.0

- lints: ^5.1.1
- build_runner: ^2.4.15
- test: ^1.25.15

## 1.8.6

- ✨♻️ Improve cast method in APIResponse
  - Add error parameter to cast method for more flexibility
  - Include additional requires authentication in the copied APIResponse object.

## 1.8.5

- refactor(api):
  - 🔨 improve payload handling in resolveBody and resolveBodySync
  - 🔨 `UNAUTHORIZED`, `BAD_REQUEST`: Allow `error` as `payload` in response generation.

- swiss_knife: ^3.2.3
- yaml: ^3.1.3
- stream_channel: ^2.1.3

## 1.8.4

- `APIRoot`:
  - `_callZoned`: allow an `APIResponse` to be thrown as response.

## 1.8.3

- `ZoneField`:
  - `createContextZone`: added parameter `zoneValues`.
  - `createSafeContextZone`:
    - Added named parameters `zoneSpecification` and `zoneValues`
    - Changed `handleUncaughtError` to named parameter.

- `APIRoot`:
  - `_callZoned`:
    - Fix closure memory leak.
      - Optimize and avoid a new closure on parameter `handleUncaughtError` for every `Zone` created
        through `currentAPIRequest.createSafeContextZone`. Now using a single `ZoneSpecification` instance.
      - Ensure that `currentAPIRequest.disposeContextZone(callZone)` is always called.

- async_extension: ^1.2.14
- test: ^1.25.14

## 1.8.2

✨♻️ Add `Time` operators for addition `+` and subtraction `-`.

- New `DurationToTimeExtension`: `Duration`.`toTime()`

- async_extension: ^1.2.13
- reflection_factory: ^2.4.8

- build_runner: ^2.4.14
- test: ^1.25.13

## 1.8.1

- map_history: ^1.0.6
- shelf_letsencrypt: ^2.0.1

## 1.8.0

- `ZoneField`:
  - `_zones`: optimize using `Queue`.
  - Added `createSafeContextZone` (handles Uncaught Errors).

- `APIRoot`
  - `_callZoned`: use `currentAPIRequest.createSafeContextZone` and avoid Uncaught Errors that can quit a server.

- `APIServerWorker`:
  - `_startLetsEncrypt`: allow multiple domains.
  - `letsEncrypt.startServer`:
    - Pass `checkCertificate: letsEncryptProduction,`

- sdk: '>=3.5.0 <4.0.0'

- shelf_letsencrypt: ^2.0.0
- map_history: ^1.0.4
- gcloud: ^0.8.18

- lints: ^4.0.0
- dependency_validator: ^4.1.2
- test: ^1.25.12
- coverage: ^1.11.1
- build_runner: ^2.4.13

## 1.7.32

- reflection_factory: ^2.4.7

## 1.7.31

- `HTMLInput._resolveInput`: ensure that `DataTime` values are UTC.

- `APIDBModule`:
  - Added `_addScriptFixDateTime` and `_fixParametersDateTime` (used by `insert`).
  - `_writeInputTable`: id with link to the `select` route.
  - `select`:
    - Show entry index.
    - JSON url with query parameters.

## 1.7.30

- `APITestConfigDockerDB`:
  - Added field `cleanContainer`.

- `APITestConfigDockerPostgreSQL`:
  - Added fields `postgresPort`, `maxConnections` and `logStatement`.
  - constructor: `super.cleanContainer`.

- `APITestConfigDockerMySQL`:
  - constructor: `super.cleanContainer`.

- docker_commander: ^2.1.7

## 1.7.29

- reflection_factory: ^2.4.6

## 1.7.28

- `EntityAccessRules._simplified`:
  - Fix: Added parameter `masker`.

## 1.7.27

- `EntityAccessRuleType`:
  - Added `mask`.

- `EntityAccessRules`:
  - Added field `masker`.
  - Added getter `cached`.
  - Added `hasRuleType`.

- gcloud: ^0.8.17
- coverage: ^1.11.0

## 1.7.26

- reflection_factory: ^2.4.5
- gcloud: ^0.8.16

## 1.7.25

- `APISecurity`:
  - `onNewAPIToken`: added parameter `request`.

- yaml_writer: ^2.0.1
- args: ^2.6.0
- logging: ^1.3.0
- crypto: ^3.0.6
- path: ^1.9.1
- coverage: ^1.10.0

## 1.7.24

- `APISecurity`:
  - `refreshAPIToken`: after `refreshToken` and create a new token, populate permissions calling `getCredentialPermissions`.

- gcloud: ^0.8.15

## 1.7.23

- `SQL`:
  - Added `copy`, `isSharedDummy`, and `ensureNotSharedDummy`.
  - Fix `generateInsertRelationshipSQLs`: use `ensureNotSharedDummy`.

- meta: ^1.16.0

## 1.7.22

- `APIModuleProxyHttpCaller`:
  - Optimize `parseResponse`.
  - `doRequest`:
    - Added parameter `returnType`.
   - Only use `responseType = 'arraybuffer'` if the `returnType` is `Uint8List`; otherwise, use `responseType = 'text'`.

- `HTMLInput`:
  - Added empty option for enums.

- statistics: ^1.1.3
- swiss_knife: ^3.2.2
- mercury_client: ^2.2.4
- shelf_static: ^1.1.3
- gcloud: ^0.8.13

## 1.7.21

- `Time.fromBytes`:
  - Handle 7 bytes encoding from PostgreSQL.

## 1.7.20

- `Pool`:
  - `removeFromPool`: call `closePoolElement`.

## 1.7.19

- `Pool`:
  - `_catchFromPopulatedPool`: call `disposePoolElement` on invalid elements.

## 1.7.18

- `EntityReferenceBase`:
  - Added `disposeInternalHandlers` and `resolve`.

- coverage: ^1.9.1

## 1.7.17

- `EntityReference`:
  - Fix `set` for `null` value.

## 1.7.16

- `EntityReferenceBase`:
  - Optimize `_resolveEntityHandler`: avoid multiple `null` resolutions. 
  - Optimize `_resolveEntity`: avoid uncessary call to `entityProvider` when `entity` and `id` are `null`.
  - Added `resolveTypeName`: avoid `type.toString()`.
  - Optimize `_isInvalidEntityType`: avoid multiple `==` calls.

- data_serializer: ^1.2.1
- crypto: ^3.0.5

## 1.7.15

- `ConditionSQLEncoder`:
  - `encodeConditionValuesWithOperator`: Fix encoding for `null` values to use `IS NULL` and `IS NOT NULL`.

- statistics: ^1.1.2

## 1.7.14

- `APIModuleProxyHttpCaller`:
  - `isJsonResponse`: Improve logic for determining JSON response types.
  - `isByteArrayResponse`: Improve logic for determining raw bytes response types.

- swiss_knife: ^3.2.1

## 1.7.13

- `EntityHandler`:
  - Added `fieldsEntityAnnotations`.
  - Added `fieldsWithTypeAndAnnotations`.
  - `fieldsWithEntityReference`, `fieldsWithEntityReferenceList`: ensure unmodifiable.
  - `fieldsWithTypeListEntityOrReference`: do not return hidden fields (`@EntityField.hidden()`).

- sdk: '>=3.4.0 <4.0.0'

- data_serializer: ^1.2.0
- reflection_factory: ^2.4.4
- statistics: ^1.1.1
- collection: ^1.19.0
- shelf: ^1.4.2
- http: ^1.2.2
- test: ^1.25.8
- coverage: ^1.9.0

## 1.7.12

- `APISecurity`:
  - `resolveRequestCredentials`: call `validateUnknownToken` to allow external tokens.

## 1.7.11

- `LoggerHandler`: optimize `logBuffered`.

## 1.7.10

- `APIToken`, `APICredential`: added field `refreshToken`.

- `APISecurity`:
  - Added `onNewAPIToken`, `validateUnknownToken`, `validateRefreshToken`.

- shared_map: ^1.1.9
- reflection_factory: ^2.4.3

## 1.7.9

- `EntityHandlerProvider`:
  - Optimize `_getEntityHandlerImpl`.

- `ClassReflectionEntityHandler`:
  - Optimize `copy`.

- `DBEntityRepository`:
  - Optimize `hasReferencedEntities`.

- `EntityResolutionRules`:
  - Added: `isAnyEagerEntityType`, `isAnyEagerEntityTypeInfo`, `isAnyLazyEntityType`, `isAnyLazyEntityTypeInfo`.

- `EntityReference`
  - Added `fromEntityInstantiator` and `hasEntity`.
- New `EntityInstantiator` and `EntityInstantiatorHandler`.

- `EntityHandler`:
  - Added `getIDFromMap` and `toEntitiesMapByIdMap`.
- `EntityRepository`: added `getEntityMapID`.

- `Time`: set all fields `final`.

- `APIResponse`: added metric `API-response-json`.

- reflection_factory: ^2.4.2

## 1.7.8

- `DBSQLMemoryAdapter`:
  - `_selectEntries`: add support for `limit`.

## 1.7.7

- `EntityHandler`:
  - `_resolveValueAsUInt8List`: handle `hex:` and `base64:` prefixed data.

## 1.7.6

- `EntityHandler`:
  - Added `getIDs`.

- `EntitySource`, `EntityRepository`:
  - Added `existIDs`, `selectIDsBy` and `selectIDsByQuery`.

- `DBRelationalAdapter`:
  - Added `parseIDs`.

## 1.7.5

- New `IterableEntityReferenceExtension` and `IterableEntityReferenceListExtension`.

- `EntityReference`: added `idAsInt` and `idNotNullAsInt`.
- `EntityReferenceList`: added `idsAsInt` and `idsNotNullAsInt`.

## 1.7.4

- `TimedMap`:
  - Added keyTimeoutChecker

## 1.7.3

- `MapAsCacheExtension`:
  - Added `getIfCached`.
  - Exposed `checkCachedEntry`.

## 1.7.2

- New `MapOfCachesExtension` and `RecordExtension`.

- reflection_factory: ^2.4.0
- docker_commander: ^2.1.6
- meta: ^1.15.0
- archive: ^3.5.1
- build_runner: ^2.4.10
- test: ^1.25.5
- coverage: ^1.8.0

## 1.7.1

- `DBPostgreSQLAdapter`:
  - Fix `_parseConstraint` for enums with single values.

## 1.7.0

- `ConditionParameter`:
  - Added `contextKeyPosition` with the parameters position of the key.
  - `getValue`: improve key and index resolution.
  - :boom: **Breaking Change**:
    - `contextPosition`: the index is now resolved using all parameters, not only the positional ones.
      - Now `baz` will resolve `contextPosition` as `2` and not `1`: ` foo == ? ||  bar == ?:x || baz == ? ` 

- args: ^2.5.0
- meta: ^1.14.0
- googleapis_auth: ^1.6.0
- test: ^1.25.3

## 1.6.15

- `APIModuleProxyTargetResolver`: added parameter `errorHandler`.
- `APIModuleProxyCaller.resolveTarget`: added parameter `errorHandler`.

- `APIModuleProxyDirectCaller` and `APIModuleProxyHttpCaller`:
  - Added field `errorHandler`.
  - Added static field `defaultErrorHandler`.

- `APIModuleProxyCallerListener`
  - Added static field `defaultErrorHandler`.

- `APIModuleProxyCallerResponseError`:
  - Added fields: `request`, `responseStatus`, `module`, `methodName` and `parameters`.

- Removed deprecated `APIModuleHttpProxy` (use `APIModuleProxyHttpCaller`).

## 1.6.14

- `APIToken`: fix the constructor initialization of field `duration`.

## 1.6.13

- `Condition`: added `isIDCondition`

- `DBSQLMemoryAdapter`: optimize `_selectEntries` for `Condition`s that only depends on IDs.

## 1.6.12

- `LoggerHandler`:
  - Added `isLoggingAll` and `isLoggingDB`.
  - Optimize `parent`, `rootLogger` and `root`.

## 1.6.11

- `TableScheme`: optimize `getFieldReferencedTable`.

- `DBSQLMemoryAdapter`:
  - optimize `_resolveEntityMap` and `_resolveEntityFieldRelationshipTable`.

- `APIServerConfig`: added `logQueue`.

- `EntityRepository`:
  - `_storeAllFromJsonImpl`: optimize loading of entities from JSON (split in blocks of 100 entries per store).

## 1.6.10

- reflection_factory: ^2.3.4

## 1.6.9

- `ClassReflectionEntityHandler`:
  - `getFields`: call `reflection.getJsonFieldsVisibleValues` (avoid issues with `JsonHidden.fields`).

- reflection_factory: ^2.3.3

## 1.6.8

- `LoggerHandler`:
  - Added `useLogQueue`, `disableLogQueue` and `enableLogQueue`.

- New `APIModuleProxyCallerError`:
  - Implemented by `APIModuleProxyCallerResponseError`.

- `APIModuleProxyDirectCaller`:
  - Throw `APIModuleProxyCallerResponseError` for `APIResponse`s with `ERROR` status.
- `APIModuleProxyHttpCaller`:
  - Throw `APIModuleProxyCallerResponseError` for error `HttpResponse`s.

- Optimize `DBAdapter` and `DBEntityRepository`.

- async_extension: ^1.2.12
- mercury_client: ^2.2.2
- async_extension: ^1.2.9
- googleapis_auth: ^1.5.1
- build_runner: ^2.4.9

## 1.6.7

- `EntityHandler`: added `normalizeID` and `normalizeIDs`.

- `EntityReference.fromID`: use `_normalizeID`.
- `EntityReferenceList.fromIDs`: use `_normalizeIDs`.

## 1.6.6

- `APIServerConfig`:
  - Added field `development` and `serverResponseDelay`.
  - Added option `server-response-delay`.

- `APISecurity`:
  - Fixed `disposeAuthenticationData`.
  - Added `disposeAuthenticationToken`.

- `APITokenStore`:
  - Added `removeTokenData`.

## 1.6.5

- `EntityAccessRules`:
  - Fix `toJsonEncodable` to allow rules to be applied to sub-entities. 

- `APIResponse` extension on `Future` and `FutureOr`:
  - Added `payloadAsyncOr`.

- `LoggerHandler`:
  - `flushMessages`: added parameter `delay`.

- async_extension: ^1.2.7
- reflection_factory: ^2.3.1
- postgres: ^2.6.4
- googleapis_auth: ^1.5.0

## 1.6.4

- `EntityReference`:
  - Added `idNotNull`, `idAs` and `idNotNullAs`
- `EntityReferenceList`:
  - Added `idsAs` and `idsNotNullAs`.

- `LoggerHandler`:
  - Added `flushMessages`.

- `APIServer` and `APIServerWorker`:
  - `_startImpl`: call `flushMessages` before return.

## 1.6.3

- `APIServer`: allow return of `List<int>` as JSON. 

## 1.6.2

- `DBEntityRepository`:
  - Optimize `_resolveRelationshipFields`.

- `LoggerHandlerIO`:
  - `printMessage`: add a message queue for printing log messages asynchronously.

- http: ^1.2.1

## 1.6.1

- statistics: ^1.1.0
- swiss_knife: ^3.2.0
- shared_map: ^1.1.8
- mercury_client: ^2.2.1
- meta: ^1.12.0
- logging: ^1.2.0
- mime: ^1.0.5
- gcloud: ^0.8.12
- path: ^1.9.0
- archive: ^3.4.10
- http: ^1.2.0

- build_runner: ^2.4.8
- test: ^1.25.2

## 1.6.0

Dart 3.3.0 compatibility.

- sdk: '>=3.3.0 <4.0.0'

- data_serializer: ^1.1.0
- yaml_writer: ^2.0.0
- project_template: ^1.1.0
- hotreloader: ^4.2.0

## 1.5.28

- `ClassReflectionEntityHandler.getFields`: optimize using `reflection.getFieldsValues`.

- async_events: ^1.1.0
- reflection_factory: ^2.3.0

## 1.5.27

- `SQLGenerator`:
  - Added `generateAddUniqueConstraintAlterTableSQL`.
- `DBSQLAdapter`:
  - `_checkDBTablesImpl`: Added check for `missingReferenceConstraintsSQLs`, `missingUniqueConstraintsSQLs` and `missingEnumConstraintsSQLs`.
- New `TableUniqueConstraint`.
- `EntityHandler`:
  - Added `getFieldsEnumTypes`, `getFieldsEntityTypes` and `getAllFieldsWithEntityAnnotation`.
- New `DBException` and `TransactionErrorResolver`.
- `DBAdapterException`:
  - Added field `previousError`.
- `DBPostgreSQLAdapter`:
  - `resolveError`: pass `previousError`.
- New `RecursiveToString`.
- Add `RecursiveToString` interface to `EntityFieldInvalid` and `TransactionOperation`.

## 1.5.26

- `DBSQLMemoryAdapter`:
  - Added index for relationship tables.
- `InitializationStatus`:
  - Added fields `_initializingTime` and `_initializedTime`.
  - Logging initialization time.

## 1.5.25

- Fix `DBPostgreSQLAdapter._parseConstraint`.

## 1.5.24

- `APIModuleProxyCallerListener`: fix `resolveResponse` for `null` response.

## 1.5.23

- `EntityAccessRules`:
  - Added `toJsonEncodable` (moved from `APIServer`).
- New `APIModuleProxyCallerListener` base class.
- `APIModuleProxyDirectCaller`:
  - Added `responsesAsJson`.
  - Now capable to simulate a JSON serialization/deserialization for unit tests.

- reflection_factory: ^2.2.8

## 1.5.22

- `DBAdapterCapability`:
  - Added `constraintSupport`.
- `TableScheme`:
  - Added `constraints`.
- New `TableConstraint`, `TablePrimaryKeyConstraint` and `TableEnumConstraint`.
- `SQLGenerator`:
  - Added `generateAddEnumConstraintAlterTableSQL`.
- `MapAsCacheExtension`:
  - Added internal `_checkCachedEntry` to handle `TimedMap.checkEntry`.

## 1.5.21

- `APIRouteBuilder`:
  - `_resolveRequestParameterValueAsBytes`: allow `hex:...` format.

## 1.5.20 

- Better error message for null `getRepositoryAdapterByTableName` and `getEntityRepositoryByType`.

## 1.5.19

- New `DateTimeToTimeExtension`:
  - New `toTime`.

- reflection_factory: ^2.2.7
- coverage: ^1.7.2

## 1.5.18

- shelf_gzip: ^4.1.0

## 1.5.17

- `APIServerWorker`:
  - Improve error 500 logging.

## 1.5.16

- `APIServer`:
  - added `resolveBodySync`
-`APIRequest`, `APIResponse` and `Transaction`.
  - Added `disposeAsync`.
- `APIServerWorker`:
  - `_processAPIResponse`: optimize `Response` resolution.
  - Call `APIResponse.disposeAsync` instead of `.dispose`.

## 1.5.15

-`APIRequest`, `APIResponse` and `Transaction`.
  - Added `dispose`. 
- `APIServerWorker._processAPIResponse`: call `APIResponse.dispose`.

## 1.5.14

- `DBMySQLAdapter` and `DBPostgreSQLAdapter`:
  - Add finalizer to ensure that the DB connection is closed when the wrapper is collected. 
- Fix ˜KeyConditionNotIN`.

## 1.5.13

- `LoggerHandlerIO`:
  - Added `APIPlatform` properties:
    - `bones_api.log.max_file_length`, `bones_api.log.max_rotation_files`.
- `LogFileRotate`:
  - Optimize `needRotation`.
- `APIPlatform`:
  - Added `getPropertyAs`, `propertiesKeys`, `setProperty` and `applyProperties`.
- `DBAdapter`:
  - `isConnectionValid`: added parameter `checkUsage`.

## 1.5.12

- `APIServerConfig`:
  - Added properties: `cacheStaticFilesResponses`, `staticFilesCacheMaxMemorySize` and `staticFilesCacheMaxContentLength`.
- `APIConfig`:
  - `getAs` and `getPath`: also tries to parse the value to the returned type.

## 1.5.11

- New `APIServerResponseCache`.

## 1.5.10

- `printZoneError`: reduce print calls.

- shared_map: ^1.1.7
- petitparser: ^6.0.2

## 1.5.9

- reflection_factory: ^2.2.5
- shared_map: ^1.1.6

## 1.5.8

- `EntityHandler`:
  - Added `_resolveTransaction`: improve current `Transaction` resolution.
- `DBSQLMemoryAdapter`:
  - Using `catchFromPool`/`releaseIntoPool` to simulate connection/context usage
    and indicate heavy use of connections in tests.

## 1.5.7

- `SQLGenerator`:
  - `generateCreateTableSQL`: fix `CONSTRAINT` of fields with `EntityReference`.

## 1.5.6

- `APIRepository`:
  - Expose `countByQuery`.

## 1.5.5

- lints: ^3.0.0
  - Apply new lints fixes.
- shared_map: ^1.1.5

## 1.5.4

- `APISecurity`:
  - Ensure that `_sessionSet` (`APISessionSet`) is using `_sharedStoreField`.
- `APITokenStore`:
  - Also call `_resolveSharedTokensByUsername` from constructor, to fully pre-initialize it.

- shared_map: ^1.1.4

## 1.5.3

- shared_map: ^1.1.1

## 1.5.2

- `APIServerConfig`:
  - Fix `name` and `version` resolution

## 1.5.1

- new `APIServerConfig`:
  - Holds the configuration need for `APIServer` and `APIServerWorker`.
  - Can be created from command-line arguments or a JSON object.

- Created an abstract base class `_APIServerBase` for  `APIServer` and `APIServerWorker`.
  - `start` and `stop` methods, delegating to `startImpl` and `stopImpl`.
  - Add a new boolean property `isStarting` to determine if the server is in the process of starting.

- `APIServer`
  - Support for spawning auxiliary workers in separate isolates when needed.
  - Starting and stopping of auxiliary `APIServerWorker` instances using isolates. Main worker starts normally.

- New `APIServerWorker` to handle multi-worker `APIServer`.
  - Add `_processWhileInitializing` to handle API requests while the server is still initializing,
    including a timeout for initialization.

- `APIRequest`:
  - Can also handle metrics.
  - Added `transactions` field, automatically populated with all the `Transactions` of the request.

- `APIRequest` and `APIResponse`:
  - Improved metrics: added `description` parameter.
  - Added `Transaction`s duration to `Server-Timing`.

- `APIRoot:`
  - Added `isIsolateCopy`.

- `DBAdapterCapability`:
  - Added `multiIsolateSupport`;

- `DBAdapter`
  - Added `auxiliaryMode` and `enableAuxiliaryMode`.
  - `DBSQLMemoryAdapter` and `DBObjectMemoryAdapter` don't support `auxiliaryMode`, since they don't support `multiIsolateSupport`.

- `SQLGenerator.generateCreateTableSQL`: skip annotated hidden fields.

- `APISessionSet`: using `SharedStoreField` and `SharedMapField` to store the the sessions.

- New `APITokenStore`:
  - Shared tokens among `Isolate`s. 

- shared_map: ^1.0.10
- args_simple: ^1.1.0
- coverage: ^1.7.1
- vm_service: ^13.0.0

## 1.5.0

- sdk: '>=3.2.0 <4.0.0'
  - Simple workaround for Kernel/Fasta issue https://github.com/dart-lang/sdk/issues/54062

- reflection_factory: ^2.2.4

## 1.4.37

- `DBObjectGCSAdapter`:
  - Fix cached file parent directory creation. 

## 1.4.36

- `APIConfig`: fix resolution of variables keys.
- `DBAdapter`:
  - Added parameter `populateSourceVariables`: allow variables in populate source.
- Improved related tests.

- data_serializer: ^1.0.12
- hotreloader: ^4.1.0

## 1.4.35

- `DBSQLMemoryAdapter._findFieldsReferencedTables`: Fix referenced field name.

## 1.4.34

- `APIConfig`: added field `test`.
- `DBSQLMemoryAdapter`:
  - Fix `_findFieldsReferencedTables`:
    - Normalize entity field to table column name.
- `DBSQLAdapter`:
  - Fix`_checkDBTableScheme`:
    - Normalize entity field to table column name.
  - Fix `checkDBTableField`:
    - Allow `EntityReferenceList` fields.

## 1.4.33

- `EntityReferenceBase`: added `isNotNull`.
- New `NullEntityReferenceBaseExtension` and `NullEntityReferenceExtension`.
- meta: ^1.11.0
- hotreloader: ^4.0.0
- archive: ^3.4.6

## 1.4.32

- `APIModuleProxy`: added `ignoreMethods`.
- reflection_factory: ^2.2.3

## 1.4.31

- Added `EntityHandler.constructors`.
- `EntityHandler._createFromMapDefaultImpl`: improve `UnsupportedError` message.

- statistics: ^1.0.26
- data_serializer: ^1.0.11
- docker_commander: ^2.1.5
- postgres: ^2.6.3
- archive: ^3.4.5
- collection: ^1.18.0
- dependency_validator: ^3.2.3
- coverage: ^1.6.4
- test: ^1.24.7

## 1.4.30

- `EntityResolutionRules`:
  - New factory constructor `fetchTypes`.

- docker_commander: ^2.1.2

## 1.4.29

- New abstract class `DBConnectionWrapper`:
  - Implementations `DBMySqlConnectionWrapper` and `PostgreSQLConnectionWrapper`.
- `Pool`
  - Added `createPoolElementForced` (non-nullable).
  - `_catchFromPopulatedPool`: now can return null. 
- `DBAdapter`:
  - New `connectionInactivityLimit`.
  - `isConnectionValid`:
    - `MySQL` and `PostgreSQL`: checking `connection.isInactive`.
 
- Using `Graph` to resolve the correct order of `CreateTableSQL` and to populate samples.
- Checking `SQLBuilder` order and warning invalid orders.

- `EntityReferenceList.fromJson`:
  - Fix issue with some entities null in the JSON.
- `APIRouteBuilder._apiMethodInvocation`:
  - Check if returned value is a `FutureOr<APIResponse>` or return an `APIResponse.error`.

- graph_explorer: ^1.0.2
- ascii_art_tree: ^1.0.6
- docker_commander: ^2.1.1
- petitparser: ^6.0.1
- archive: ^3.3.9

## 1.4.28

- `getTableScheme`, `getTableSchemeImpl` and `getTableSchemeForEntityRepository`:
  - Added optional `contextID` parameter to allow multiple calls with the
    same `contextID` to share internal caches.
- `DBMySQLAdapter` and `DBPostgreSQLAdapter`:
  - Optimize `getTableScheme` and `getRepositoriesSchemes`
    with use of `contextID` and internal shared caches.

- async_extension: ^1.2.5

## 1.4.27

- `DBSQLAdapter`:
  - `_checkDBTableScheme`: ignore fields annotated with `EntityField.hidden`.
- reflection_factory: ^2.2.1
- mercury_client: ^2.2.0
- archive: ^3.3.8

## 1.4.26

- `APIServer`:
  - Integrate `LetsEncrypt` logger with `APIServer` logger.
- shelf_letsencrypt: ^1.2.2
- dart_spawner: ^1.1.0
- vm_service: ^11.10.0

## 1.4.25

- `SQLBuilderListExtension`:
  - `bestOrder`: fix dependencies order of table relationships.
- `EntityRepositoryProviderExtension`:
  - `storeAllFromJson`: store by `allRepositories` orders.

## 1.4.24

- async_extension: ^1.2.3
- docker_commander: ^2.1.0 

## 1.4.23

- New `FutureOrAPIResponseExtension` and `FutureAPIResponseExtension`.

- async_extension: ^1.2.2
- reflection_factory: ^2.2.0

## 1.4.22

- `APIServer`:
  - `_resolvePayload`:
    - Better resolution of `MimeType` when `content-type` header is not provided.
    - String `MimeType`s: use `charsetEncoding` to decode the `String`.
    - Optimize load of payload bytes as `Uint8List`.

- async_extension: ^1.2.0
- data_serializer: ^1.0.10
- gcloud: ^0.8.11
- test: ^1.24.6
- vm_service: ^11.9.0

## 1.4.21

- `ConditionSQLEncoder`:
  - `resolveValueToCompatibleType`: force `DateTime.toUtc()` to avoid DB adapter issues.
- `Transaction`
  - Added `waitOperation`.
    - Added `timeout` parameter.
- `EntityRepository`:
  - `ensureStored` implementations (`DBRelationalEntityRepository`, `DBEntityRepository`, `IterableEntityRepository`):
    - Avoid multiple `store` of the same entity in the same [Transaction].
      - Fix issue with unique fields.
    - Throws `RecursiveRelationshipLoopError` if a loop is detected. 
- `EntityFieldInvalid`:
  - Added field `operation`. 
- Added missing `APIRequestMethod.HEAD`.
- `EntityHandler`:
  - Avoid recursive loop call to `_validateFieldValueImpl`.
- `APIDBModule`:
  - select: sort entities by id.
  - update: fix enum selected option (`HTMLInput`).
- `LogFileRotate`:
  - Fix `needRotation` for a log file not created yet.

- async_events: ^1.0.12
- stream_channel: ^2.1.2
- gcloud: ^0.8.10
- postgres: ^2.6.2
- petitparser: ^5.4.0

## 1.4.20

- `ConditionElement`:
  - Added field `parent`.
  - Added `isInner`.
- `EncodingContext`:
  - `resolveEntityAlias`:
    - Better alias naming for `_ref` and `_rel` tables.
    - Better naming for long names.
- `DBRelationalEntityRepository._getCachedEntitiesRelationships`:
  - Fix issue with `EntityReferenceList` and `EntityReference` values.
- New `LogFileRotate` (used by default when logging to files).
- `APIServer`: log `Response.internalServerError` (error 500  responses) as severe.

- shelf_letsencrypt: ^1.2.1
- http: ^1.1.0

## 1.4.19

- Update `bones_api_template.tar.gz`.

## 1.4.18

- `ConditionEncoder`:
  - `encodeEncodingValueList`: fix SQL encoding of empty list as `( null )` and not `( )`.

## 1.4.17

- `logErrorMessage` and `logDBMessage`: fix resolution of `MessageLogger`.

## 1.4.16

- API Config:
  - Allow  `log.all`, `log.error` and `log.db` to files.
- `DBAdapter`:
  - Better `boot` hierarchy.
  - `registerAsDbLogger` loggers of implementations of `DBAdapter`.
- `LoggerHandler`:
  - Added `resolveLogDestiny` and `logBuffered`.
- `DBAdapterException`:
  - Added field `operation`. 

## 1.4.15

- `SQLBuilderListExtension`:
  - Optimize `bestOrder`:
    - Use internal Quick Sort algorithm for better pivot selection (producing a better order of elements).

## 1.4.14

- `APIRouteBuilder.apiMethod`:
  - Ignores framework methods from `APIModule` that could be interpreted as routes.
- `SQLBuilder`:
  - Added `mainTable` getter.
    - Used for better sorting using table name (`sorteByName`).

- resource_portable: ^3.1.0
- collection: ^1.17.2
- test: ^1.24.4
- vm_service: ^11.8.0

## 1.4.13

- `Initializable._finalizeInitializationWithDeps`:
  - When finalizing root `Initializable`: wait for still initializing dependencies. 
- Fix `InitializationChain._completeCircularDependency`:
  - Check if `Completer` is already completed before call `complete`.
- build_runner: ^2.4.6

## 1.4.12

- Fix `GroupConditionOR.cast`.
- `ConditionSQLEncoder.keyFieldReferenceToSQL`: throw exception when a field can't by found in table.

## 1.4.11

- Added `APIModuleProxyCaller` and `APIModuleProxyDirectCaller`.
- Rename `APIModuleHttpProxy` to `APIModuleProxyHttpCaller`.
- reflection_factory: ^2.1.6

## 1.4.10

- Added `StringUtils.toLowerCaseSimpleCached`.
- Optimize `Json.defaultFieldNameResolver`. 
- Optimize `FieldsFromMap.getFieldsValuesFromMap`.

- async_extension: ^1.1.1
- reflection_factory: ^2.1.4

## 1.4.9

- New `WeakList`.
- Added `DBAdapter.instances`.
- `Transaction`:
  - `_onErrorZoneUncaughtError`: get the `error`'s `Transaction` and pass it to `printZoneError` as message.
  - Added `Transaction.openInstances`.
  - Added `canPropagate` to indicated that a `Transaction` can have multiple operations.
  - Added `initTime`, `endTime` and `duration` getters.
  - Log slow and long transactions.
  - `_onExecutionError`: only logs and rethrows the error in the 1st error notification.
  - `_abortImpl`:
    - call `_transactionCompleter.complete` instead of `completeError` to avoid issues with hidden error `Zone`.
- `TransactionOperation`:
  - Added `initTime`, `endTime` and `duration` getters.
- `TransactionAbortedError`:
  - Renamed `abortError` to `error`.
  - Renamed `abortStackTrace` to `errorStackTrace`.
- Added `APIRouteConfig`.
- `APIRouteHandler.call`: log response time.
- `DBMySQLAdapter` and `DBPostgreSQLAdapter`.
  - Allow `minConnections` and `maxConnections` from config.
  - `getTableSchemeImpl` and `getTableFieldsTypesImpl`: fix `releaseIntoPool` and `disposePoolElement` behavior.
- `DBEntityRepository`: optimize `_getRelationshipFields`.
- `DBAdapter`:
  - added `isTransactionWithSingleOperation`.
  - Fix `executeTransactionOperation`: identify single operation transactions.
  - Fix `createPoolElement`: respect `maxConnections` with correct `poolAliveElementsSize` calculation.
  - Added `cancelTransactionResultWithError, `throwTransactionResultWithError` and `resolveTransactionResult`.
    - Used by `openTransaction` result resolution.
- `Pool`:
  - Fix `poolDisposedElementsCount` to also count `_invalidatedElementsCount`.
  - Fix `_catchFromEmptyPool`:
    - allow `createPoolElement(force: true)` if reached the limit and can't catch a reused element. 
- `InitializationStatus`:
  - New `finalizing` status.
- `InitializationChain`:
  - Fix `_isParent`
    - Avoid analyzing dependencies of `initializable` if it exists in the parent's tree.
- `Initializable`
  - `_doInitializationImpl`: allow circular initialization with timeout.

- lints: ^2.1.1
- build_runner: ^2.4.5

## 1.4.8

- `DBEntityRepository`
  - `_resolveEntitiesSubEntities`: fix passing of parameter `resolutionRules` on special case.

- args: ^2.4.2

## 1.4.7

- `APIServer`:
  - `_redirectToHttpsMiddleware`: do not redirect `/.well-known/acme-challenge/` paths.
- sdk: '>=3.0.0 <4.0.0'
- collection: ^1.17.1
- googleapis_auth: ^1.4.1
- shelf_letsencrypt: ^1.2.0
- lints: ^2.1.0

## 1.4.6

- `ConditionEncoder`:
  - Fix `_resolveValueToTypeImpl`:
    - Convert `Enum` values to `String` calling `Enum.name`.
    - Convert `Enum` values to `int|num|BigInt` calling `Enum.index`.
- reflection_factory: ^2.1.3

## 1.4.5

- `DBSQLAdapter`:
  - Now checks for missing reference columns.
  - Suggest `ALTER TABLE` with CONSTRAINTs.
- `SQLGenerator`:
  - `generateAddColumnAlterTableSQL`:
    - Handle enums and references.
    - Generate CONSTRAINTs for `FOREIGN KEY` and `UNIQUE`.

## 1.4.4

- `AlterTableSQL`:
  - Added `indexes`.
  - `buildSQL`: implement `ifNotExists` for `ADD COLUMN`.
- `SQLGenerator`:
  - Added `generateAddColumnAlterTableSQL`.
- `DBSQLAdapter`:
  - `checkDBTables`:
    - Now prints in the log a suggestion of `ALTER TABLE` SQLs to fix missing table columns.
- args: ^2.4.1
- crypto: ^3.0.3
- gcloud: ^0.8.8
- http: ^0.13.6
- shelf: ^1.4.1
- shelf_static: ^1.1.2
- yaml: ^3.1.2

## 1.4.3

- `DBAdapter`:
  - Added `checkDB`: checks DB tables and fields.
    - Moved call to `generateTables` to `checkDB`. 
  - `createPoolElement`: optimize calls to `createConnection` when creating multiple connections simultaneously.
- `FieldsFromMap`:
  - Added `getFieldsKeysInMap`.
- `TableScheme`:
  - Added `relationshipTables`.
- `EntityHandler`:
  - Fix `valueToDynamicNumber` for `DateTime` types.
- Added `APIEntityTypeNullableExtension` to avoid resolution to `APIEntityObjectExtension` on `Type?` variables.
- `SQLBuilder`: added logger and messages.
- `DBMySQLAdapter`:
  - Decode `TIME` SQL type as `Time` class. 
- sdk: '>=2.18.0 <4.0.0'

## 1.4.2

- `Json`:
  - Fix `_jsonEncodableProvider`: do not use `EntityHandler` if there's a registered `ClassReflection`.
- `APIServer`:
  - Fix `_toJsonEncodableAccessRules` when there's an `EntityAccessRules` for
    an entity but there's no encodable function.

## 1.4.1

- `APIModuleHttpProxy`:
  - Force `POST` request if any parameter is a `List` or `Map`. 
- `APIRouteBuilder.resolveValueByType`:
  - Renamed: `_resolveValueType` to `resolveValueByType`
  - Exposed and static.
  - Fix parsing of typed `List`, `Set` and `Map` parameters.
  - Improved tests.
- reflection_factory: ^2.1.2

## 1.4.0

- reflection_factory: ^2.1.0

## 1.3.69

- `APIAuthentication`:
  - Added `_credential` field to allow return (by `get credential`) of the `APICredential` instance used in the authentication process. 

## 1.3.68

- `APISecurity`:
  - Added `authenticateMultiple` for when the request has an `APICredential` and also a payload with credential.
- `APICredential`:
  - Added `originalCredential` field.
  - Added `APICredential.fromMap` and `checkCredential`.
- `APIDBModule`: Added `credential` support.
- async_events: ^1.0.11
- test: ^1.24.1

## 1.3.67

- `Time.toString`:
  - Fix `withSeconds` parameter.
- Added `Time.copyWith`.

## 1.3.66

- reflection_factory: ^2.0.7
- hotreloader: ^3.0.6
- statistics: ^1.0.25
- petitparser: ^5.3.0
- meta: ^1.9.1

## 1.3.65

- `decodeQueryStringParameters`:
  - Added parameter `charset`.
- swiss_knife: ^3.1.5
- resource_portable: ^3.0.2
- archive: ^3.3.7

## 1.3.64

- `APIRoot`:
  - Added `loadDependencies`.

## 1.3.63

- New `HTMLDocument`.
- `APIDBModule`:
  - Added insert & update support.
  - Added delete operation.
  - Added UI (HTML).
- `EntityHandler`:
  - Added `resolveIDs`.
  - Improve `resolveValueByType`.
- reflection_factory: ^2.0.6

## 1.3.62

- `EntityReferenceList`:
  - Fix `add`.

## 1.3.61

- Added `CreateIndexSQL`.
- `EntityField`:
  - Added `_indexed` and `isIndexed`.
  - Added constructor `EntityField.indexed()`.
- `DBSQLAdapter`:
  - Added getter `entityRepositoriesBuildOrder`.
- `DBAdapter`:
  - `allRepositories`:
    - Use `entityRepositoriesBuildOrder` to return the repositores in the build order.
- `APIDBModule`:
  - `tables`: list repositories ordered by name.
  - `dump`: list repositories in build order to allow use of the dump to populate a DB. 

## 1.3.60

- `ConditionEncoder`:
  - Fix queries using values of type `Decimal` or `DynamicInt`. 
- `ConditionSQLEncoder`:
  - Handle `Decimal` as `double`.
  - Handle `DynamicInt` as `BigInt`.

## 1.3.59

- `DBObjectGCSAdapter`:
  - Fix call to `bucket.info`: replace with `_getObjectInfo` & try/catch.

## 1.3.58

- New `DBObjectGCSAdapter`.
- New library: `bones_api_db_gcp.dart`.
- `DBObjectDirectoryAdapter`: clean code.
- `DBEntityRepositoryProvider`:
  - Added `requiredAdapters` and `requiredEntityRepositoryProviders`:
    - Used by `initializeDependencies`.
- reflection_factory: ^2.0.5
- http: ^0.13.5
- googleapis_auth: ^1.4.0
- crclib: ^3.0.0

## 1.3.57

- New `DBObjectAdapter`:
  - Base class for `DBObjectMemoryAdapter` and `DBObjectDirectoryAdapter`.
- New `DBAdapterRegister`:
  - handles `DBAdapter` registration, avoiding repetitive static code in
    `DBSQLAdapter`, `DBObjectAdapter` and `DBRelationalAdapter`.
- `EntityHandler`
  - Added `equalsValuesEntityMap`.
  - Added `getEntityIDFrom`.
  - `equalsValuesEntity` now also using `equalsValuesEntityMap`.
    - This fixes an issue for `DBSQLMemoryAdapter`. 

## 1.3.56

- `EntityReference`:
  - `disposeEntities`: force `_resolveID` before dispose.
- `EntityReferenceList`:
  - `disposeEntities`: force `_resolveIDs` before dispose.
- `APIRouteBuilder`:
  - `_resolveValueType`: resulve `List`, `Set`, `Map` generic types. 

## 1.3.55

- `APIResponseStatus`
  - Added `REDIRECT`: to perform URL/Location redirects.

## 1.3.54

- `DBObjectDirectoryAdapter`:
  - `_normalizeID`: ensure safe ID for `File` path.
- `EntityReferenceBase`:
  - Improve `_getEntityID`: allow use of `dynamic.id` if there's not `EntityHandler`. 

## 1.3.53

- petitparser: ^5.2.0
- postgres: ^2.6.1

## 1.3.52

- Renamed `DBMemorySQLAdapter` to `DBSQLMemoryAdapter`.
  - Renamed `DBMemorySQLAdapterException` to `DBSQLMemoryAdapterException`.
- `DBSQLMemoryAdapter`: `name` changed to "sql.memory".
- `DBObjectMemoryAdapter`: `name` changed to "object.memory".
- `DBMySQLAdapter`: added alias "sql.mysql".
- `DBPostgreSQLAdapter`: added alias "sql.postgresql".
- New `DBObjectDirectoryAdapter`.
- `EntityHandler`:
  - Fix `_resolveValueByEntityHandler` for when `entityRepositoryProvider` is `null`.
- `DBAdapter`:
  - Added `onClose`.

## 1.3.51

- Renamed `DBMemoryObjectAdapter` to `DBObjectMemoryAdapter`.
  - Renamed `DBMemoryObjectAdapterException` to `DBObjectMemoryAdapterException`.

## 1.3.50

- `APIServer`:
  - Added `allowRequestLetsEncryptCertificate`.
- shelf_letsencrypt: ^1.1.1

## 1.3.49

- `EntityHandler`:
  - Optimize `isValidEntityType`.
- `APIToken`:
  - Optimize `generateToken`.
- `IterableEntityRepositoryProviderExtension`:
  - `getEntityRepository`: added parameter `removeClosedProviders`.
- reflection_factory: ^2.0.4

## 1.3.48

- `APIConfig`:
  - Added `getAsMap`, `getAsList`, `getAs`.
- Added `WithRuntimeTypeNameSafe`.
- Added `ExtensionRuntimeTypeNameUnsafe`:
  - `runtimeTypeNameUnsafe`
- Added linter rules:
  - `avoid_dynamic_calls`.
  - `avoid_type_to_string`.
  - `no_runtimeType_toString`.
  - `discarded_futures`.
  - `no_adjacent_strings_in_list`.

## 1.3.47

- Improve internal use of `EntityCache`.
- `EntityReferenceBase`:
  - Added `_entityCache`.
- Optimize `_InitializationChain._isParent`.
- `APIModuleHttpProxy`:
  - `onCall`: using `Json.decoder` with `EntityHandlerProvider.globalProvider`.
- `Json`:
  - Added `decoder`.
- reflection_factory: ^2.0.3

## 1.3.46

- `Json.defaultFieldValueResolver`:
  - Improve resolution of `EntityReference` and ``.
- reflection_factory: ^2.0.1

## 1.3.45

- `KeyCondition`: added support to `>`, `>=`, `<` and `<=` operators. 
  - `KeyConditionGreaterThan`, `KeyConditionGreaterThanOrEqual`.
  - `KeyConditionLessThan`, `KeyConditionLessThanOrEqual`.
- `EntityHandler.createFromMap`: added parameter `jsonDecoder`.

## 1.3.44

- `APIRouteRule`:
  - Adde properties `globalRules` and `noGlobalRules`.
- archive: ^3.3.6
- args: ^2.4.0

## 1.3.43

- Added `APIEntityRules`.

## 1.3.42

- New `APIEntityAccessRules`, `EntityAccessRules`, `EntityAccessRulesCached` and `EntityAccessRulesContext`:
- Renamed `MergeEntityResolutionRulesError` to `MergeEntityRulesError`.
- Renamed `ValidateEntityResolutionRulesError` to `ValidateEntityRulesError`.
- `EntityAccessRules` and `EntityResolutionRules` now extends `EntityRules`.
- `APIRouteHandler`:
  - Added `entityAccessRules`.
  - Optimize `entityResolutionRules`.
- `APIResponse`:
  - Added field `apiRequest`.
- `EntityReferenceBase`:
  - `toJson`: added parameter `jsonEncoder`.
    - Fixes some to JSON issues, preserving the parent `jsonEncoder`. 
- `Json`:
  - `toJson`: expose parameter `toEncodableProvider`.
- `APIServer`:
  - `resolveBody`:
    - When converting to JSON respect the `EntityAccessRules` of the context.
- test: ^1.23.1

## 1.3.41

- `EntityResolutionRules`:
  - Added `mergeTolerant`.
  - `copyWith`: added `conflictingEntityTypes`.
  - `merge`: allowing conflicting merge when `mergeTolerant` is present.

## 1.3.40

- `EntityResolutionRules`:
  - Added `innocuous` const instance.
  - Added: `isInnocuous`, `isValid`, `validate`.
  - Added: `copyWith` and `merge`.
  - Added `ValidateEntityResolutionRulesError` and `MergeEntityResolutionRulesError`.
- Added `EntityRulesResolver`.
  - `resolveEntityResolutionRules`: returns a `EntityResolutionRulesResolved`.
  - Added `registerContextProvider(EntityRulesContextProvider)`.
- `APIRoot`:
  - Initialization register: `EntityRulesResolver.registerContextProvider`.
- Added `APIEntityResolutionRules`.
- `APIRouteHandler`: added `entityResolutionRules`.
- `APIRequest`: added `routeHandler`.
- Moved entity rules classes to `bones_api_entity_rules.dart`.

## 1.3.39

- `APIRoot._callZoned`:
  - Better handling of errors: throwing with `StackTrace`. 
- `EntityResolutionRules`:
  - Added `isEagerEntityTypeInfo` and `isLazyEntityTypeInfo`.
- `DBEntityRepository`:
  - Optimize: `resolveEntities` and `_resolveEntitiesSubEntities`.
- `APIServer`:
  - `_sendAPIResponse`: better handling of error response.
- `Time.parse`:
  - Fix issue parsing input `String` as bytes.  
- coverage: ^1.6.3

## 1.3.38

- `SQLGenerator`:
  - Remove unecessary `UPDATE CASCADE` for `id` (auto increment) references.
- reflection_factory: ^2.0.0
- async_events: ^1.0.9

## 1.3.37

- `TransactionEntityProvider`:
  - Fix `getEntityByID` implementation: wasn't passing parameter `resolutionRules` to sub-calls.
- reflection_factory: ^1.2.25

## 1.3.36

- `DBRelationalEntityRepository`:
  - `_ensureRelationshipsStored`: avoid store of relationship fields if not in `changedFields`.
- `DBMemorySQLAdapter` and `DBMemoryObjectAdapter`:
  - Construct `TableScheme` without relationship fields duplicated in the main fields.
- args: ^2.3.2
- reflection_factory: ^1.2.22

## 1.3.35

- New `testAPIServer` tool.
- Updated `bones_api_template.tar.gz`.
- shelf_gzip: ^4.0.1
- mime: ^1.0.4
- stream_channel: ^2.1.1
- test: ^1.22.2
- coverage: ^1.6.2

## 1.3.34

- reflection_factory: ^1.2.21

## 1.3.33

- reflection_factory: ^1.2.19

## 1.3.32

- `APIServer`:
  - `defaultApiCacheControl` and `defaultStaticFilesCacheControl`:
    - Added `no-transform` directive.
- reflection_factory: ^1.2.18

## 1.3.31

- `APIServer`:
  - Optimize headers.
  - Added fields: `apiCacheControl` and `staticFilesCacheControl`.
  - Better `cache-control` default values.

## 1.3.30

- statistics: ^1.0.24
- resource_portable: ^3.0.1
- swiss_knife: ^3.1.3
- archive: ^3.3.5
- mercury_client: ^2.1.8

## 1.3.29

- `DBAdapter` and `DBRepositoryAdapter`:
  - Added `doSelectAll`
- `DBMemoryObjectAdapter`:
  - Added support for `doSelectAll`.
- `APIDBModule`:
  - Added `dump` route.
  - JSON output compact: compatible with DB populate source samples.
- mime: ^1.0.3  
- path: ^1.8.3
- yaml_writer: ^1.0.3
- build_runner: ^2.3.3
- build_verify: ^3.1.0
- test: ^1.22.1

## 1.3.28

- `APIRoot._callZoned`: fix error handling.

## 1.3.27

- `APIDBModule`:
  - Added constructor parameter `name` and `onlyOnDevelopment`.
- `APISecurity`:
  - Allow call to `authenticate` with `request` parameter from an `APIModule`.

## 1.3.26

- `APIModule`:
  - Allow method routes with parameter `APIAuthentication`.
- `APIRoot._callZoned`: ensure that is catching `Future` errors.
- Added `APIConfig.development` to inform development environment. 
- Added `APIDBModule`: a development module only to show DB entities.

## 1.3.25

- `APISecurity`:
  - Added `disposeAuthenticationData`.
- swiss_knife: ^3.1.2
- pubspec: ^2.3.0
- coverage: ^1.6.1

## 1.3.24

- `APIResponse`:
  - Fix constructor parameter `headers` to ensure that it's always modifiable.
- `APIServer`:
  - Static files:
    - Added `gzip` encoding.
    - Added `cache-control` response header.
- logging: ^1.1.0
- collection: ^1.17.0
- mercury_client: ^2.1.7
- async_events: ^1.0.8
- archive: ^3.3.4
- lints: ^2.0.1
- build_runner: ^2.3.2
- test: ^1.22.0

## 1.3.23

- `APISecurity`:
  - Added `logout` and `invalidateToken`.
- Fixed `OPTIONS` method for `authenticationRoute` (`/authenticate`).
- sdk: '>=2.18.0 <3.0.0'
- petitparser: ^5.1.0

## 1.3.22

- reflection_factory: ^1.2.17
- async_events: ^1.0.7

## 1.3.21

- `APIServer`:
  - Added `useSessionID` to enable/disable the `SESSIONID` cookie.
  - Added option `cookieless` for a server that blocks all cookies.
  - Added support for `Keep-Alive`.
- `APIRequest`:
  - Added `protocol` and `keepAlive`.
- `APIResponse`:
  - Added `keepAliveTimeout` and `keepAliveMaxRequests`.

## 1.3.20

- reflection_factory: ^1.2.16

## 1.3.19

- `ClassReflectionExtension`:
  - Added: `toEntityReference`, `toEntityReferenceList` and `toList`.
- `TypeInfoEntityExtension`:
  - Added `isValidEntityReferenceType` and `isValidEntityReferenceListType`.
- `JsonDecoder.registerTypeDecoder` for `EntityReference` and `EntityReferenceList`:
  -  Allow decoding of `null` values as `EntityReference.asNull` and `EntityReferenceList.asNull`.
- reflection_factory: ^1.2.15
- shelf: ^1.4.0
- postgres: ^2.5.2
- build_runner: ^2.2.1
- test: ^1.21.6

## 1.3.18

- `APIRoot.resolveModule`: defaults to path part `#0`.
- `APIModule.resolveRoute`: defaults to path part `#1 ?? #0`.
  - Ensure that any route resolution passes through `resolveRoute` method (allowing personalization).
- `APIRouteBuilder`: allow path parts as parameter value by `parameterIndex`.
- reflection_factory: ^1.2.14

## 1.3.17

- Added `Etag`: `WeakEtag` and `StrongEtag`.
- Added `CacheControlDirective` and `CacheControl`.
- `APIResponse`:
  - Added `payloadETag` and `cacheControl`.
  - Added `APIResponse.notModified`.
- archive: ^3.3.1

## 1.3.16

- `APISecurity`:
  - Adjust `_storeTokeInfo`.
- async_events: ^1.0.6

## 1.3.15

- `DBSQLAdapter.generateCreateTableSQLs`:
  - Fix CREATE TABLE SQLs order when a field is referencing to another DB. 

## 1.3.14

- `APISecurity`:
  - `getCredentialPermissions`: Added parameter `previousPermissions`.
  - `getAuthenticationData`: Added parameter `previousData`.
- async_events: ^1.0.5

## 1.3.13

- Ensure that parameter `EntityResolutionRules? resolutionRules` is
  fully propagated while fetching and resolving entities.
- Added `TransactionEntityProvider` to correctly resolve entities while
  calling `entityHandler.createFromMap` inside a `Transaction`.
- `EntityReferenceBase`:
  - Added `typeName` for correct generation of JSON.
  - Added parameter `withEntity` to `copy`.
- Export `MimeType` and `DataURLBase64` from package `swiss_knife`.
- reflection_factory: ^1.2.13

## 1.3.12

- Add `EntityHandler.typeName` to avoid minification issues with `Type`s name.
- async_events: ^1.0.4
- reflection_factory: ^1.2.12

## 1.3.11

- `DBAdapter`:
  - Fix resolution of `EntityReferenceBase` field table. 
- `DBMemorySQLAdapter`:
  - Fix resolution of relationship tables with multiple candidates.

## 1.3.10

- `EntityReference.fromID`: accepts null ID (works like `asNull`).
- `Initializable`:
  - `InitializationChain._isParent`: improve speed of search in the parent tree.
- Fix update of `Uint8List` fields. 

## 1.3.9

- Improved `enumFromName`.
- Added `IterableEnumExtension`.
- Added `Type.tryParse`.
- `EntityReference` and `EntityReferenceList`:
  - improve `fromJson`.
- Fix `EntityRepository.selectFirstByQuery`:
  - `resolutionRules` wasn't being passed to sub calls.

## 1.3.8

- Added `APIRequest.id`.
- Added `APIRoot.currentAPIRequest`.
  - Logging messages now show the current `APIRequest.id`.  
- `/API-INFO`:
  - Now accepts a selected module. Example: `/API-INFO/user`
- Added `APIRequest.parsingDuration`.
- Added `APIRepository.count`.
- Added `DBEntityRepositoryProvider.extraDependencies`.
- Added `Transaction.parentTransaction`:
  - `cacheEntity` now also propagates cache to `parentTransaction`.
- `EntityHandler`:
  - `Uint8List` resolution: now accepts `base64`, `HEX` and `Data URL`. 
- Added `EntityReferenceList`: a version of `EntityReference` for entities lists.
- Fix `EntityRepository._entitiesTracker`: now tracked fields values are isolated from tracked entity.
- Fix `APISecurity._resolveAuthentication`: avoid multiple parallel calls for user resolution. 
- Added tests for `DBMemoryObjectAdapter`.
- reflection_factory: ^1.2.10

## 1.3.7

- Added `EntityReference`:
  An entity field wrapper that allows lazy load of sub-entities.
- Added `EntityResolutionRules` to allow lazy or eager selects.
- `EntityProvider`:
  - `getEntityByID`: Added parameter `sync`.
- reflection_factory: ^1.2.9

## 1.3.6

- Added integration with `AsyncEvent`.
- reflection_factory: ^1.2.6
- async_events: ^1.0.3
- statistics: ^1.0.23
- postgres: ^2.4.6
- shelf: ^1.3.2
- yaml_writer: ^1.0.2

## 1.3.5

- `SQL`:
  - Added `isFullyDummy`.
- `DBSQLAdapter`:
  - Improve `fieldValueToSQL` when the entity is from another adapter.
  - `updateSQL` and `doUpdateSQL`: return the ID even when the `SQL.isDummy`.

## 1.3.4

- `APIRouteBuilder`: Accepts Data URL for `Uint8List` parameters.
- `APIModuleHttpProxy.doRequest`: converts `Uint8List` to Data URL (through `Json.toJson`).

## 1.3.3

- Added `EntityResolutionRules`.
- `populateFromSource`:
  - Allow source samples with `url(path/to/file.txt)`, that will be read from a local file. 

## 1.3.2

- Clean code.

## 1.3.1

- `DBMemorySQLAdapter`, `DBMemoryObjectAdapter`, `DBPostgreSQLAdapter` `DBMySQLAdapter`:
  - Improve `toString`: show `instanceID`.
- `SQLGenerator`:
  - Fix CONSTRAINT to an entity type from another DBAdapter. 

## 1.3.0

- Clean code:
  - Renamed `MemorySQLAdapter` to `DBMemorySQLAdapter`.
  - Renamed `MemoryObjectAdapter` to `DBMemoryObjectAdapter`.
  - Renamed `SQLAdapter` to `DBSQLAdapter`.
    - Renamed `SQLEntityRepository` to `DBSQLEntityRepository`.
    - Renamed `SQLEntityRepositoryProvider` to `DBSQLEntityRepositoryProvider`.
  - Renamed `MySQLAdapter` to `DBMySQLAdapter`.
  - Renamed `PostgreSQLAdapter` to `DBPostgreSQLAdapter`.
  - Renamed `bones_api_adapter_mysql.dart` to `bones_api_db_mysql.dart`.
  - Renamed `bones_api_adapter_postgre.dart` to `bones_api_db_postgre.dart`.
  - Renamed some `lib/src/*.dart` files.

## 1.2.26

- Fix resolution of `EntityRepository` when the same instance is returned by multiple providers.
- Fix `selectByID` with null parameters and null ID.
- Fix resolution of route parameters with a type of `List` of entities. 
- sdk: '>=2.17.0 <3.0.0'
- reflection_factory: ^1.2.5

## 1.2.25

- Added `ZoneField`:
  - A field value based on the current `Zone`.
  - Used to correctly resolve `Transaction.executingTransaction` and
    allow multiple simultaneous `Transaction`s. 
- `APIRouteBuilder`:
  - Improve resolution of request parameters (entities, `Decimal` and bytes).
  - Allow resolution of entities and parameters using the request's payload.
- New `MemoryObjectAdapter`: allow storage of objects without relationships.
- Added `DBRelationalAdapter`:
  - Refactor `DBAdapter` and `SQLAdapter` to have an intermediate `DBRelationalAdapter`.
- `Transaction`:
  - Fix finalization when some complex asynchronous errors happens in the `Transaction`.
  - Added `TransactionOperationSubTransaction`, to wrap sub transactions as an operation
    of the parent transaction (used when multiple `DBAdapter`s are used in a `Transaction`).
- data_serializer: ^1.0.7
- map_history: ^1.0.3
- async_extension: ^1.0.11
- reflection_factory: ^1.2.4
 
## 1.2.24

- `bin/bones_api.dart`:
  - Fix parameter `--lib` when respawning for Hot Reload.
- Added `SQLDialect` for better handling of syntax variations.
- `SQLAdapter`:
  - Moved to `SQLDialect`:
    `sqlElementQuote`, `sqlAcceptsOutputSyntax`, `sqlAcceptsReturningSyntax`, `sqlAcceptsTemporaryTableForReturning`,
    `sqlAcceptsInsertDefaultValues`, `sqlAcceptsInsertIgnore`, `sqlAcceptsInsertOnConflict`.
- `SQLGenerator`: allow `VARCHAR PRIMARY KEY`.
- `EntityHandler`:
  - Fix `EntityCache` interaction issues:
    - Some instance were not being cached depending on the instantiation type.
    - Internal call to `Json.fromJson` were wrongly clearing the `EntityCache`.
  - Respecting new parameter `EntityCache.allowEntityFetch`.
- `APIPayload` (`APIRequest`, `APIResponse`):
  - Changed `payloadMimeType` from `String` to `MimeType`.
- async_extension: ^1.0.10
- reflection_factory: ^1.2.3
- statistics: ^1.0.22

## 1.2.23

- `APIConfig`:
  - Added `sourceParentPath`.
- `EntityRepositoryProvider`:
  - `populateFromSource`: added parameter `workingPath`.
- `DBAdapter` and `SQLAdapter`:
  - added parameter `workingPath`.
- `APIPlatform`:
  - `resolveFilePath`: added parameter `parentPath`.
- `bin/bones_api.dart`:
  - Added command `inspect`.
- Updated `lib/src/template/bones_api_template.tar.gz`.
- reflection_factory: ^1.2.2

## 1.2.22

- `SQLAdapterCapability`:
  - Fix declaration for `PostgreSQLAdapter` and `MySQLAdapter`. 

## 1.2.21

- `APIRepository`:
  - Add missing `transaction` parameters.
- `Transaction`:
  - Added `executeOrError`.
- `APIResponse`:
  - added field `stackTrace`.
- `APIRouteHandler`:
  - Added logging of route call. 
- Added `MapAsCacheExtension`.

## 1.2.20

- `SQLAdapter`:
  - generateTables: fix, to avoid generation if `capability.tableSQL` is `false`.
- reflection_factory: ^1.2.1

## 1.2.19

- `TableScheme`:
  - `getTableRelationshipReference`:
    better resolution when an entity has multiple `List` fields referencing the same entity/table.

## 1.2.18

- `Transaction`:
  - Fix synchronization of final return for long transactions. 
- Added `SQLAdapterException` and `DBAdapterException` for better exception/error handling:
  - `MemorySQLAdapterException`.
  - `PostgreSQLAdapterException`.
  - `MySQLAdapterException`.
- Added `FieldNameMapper`.

## 1.2.17

- Fix resolution of table columns to entity fields when resolving sub-entities.

## 1.2.16

- `MemorySQLAdapter`:
  - Fix delete constraint for tables without referenced fields. 
- `APIRoot`:
  - Added `getByType`.
  - Added `close` (removes from available `APIRoot` instances).
  - `stop` now also closes the `APIRoot`.
- `APIServer`:
  - `stop` now also closes the `APIRoot`.
- `EntityRepositoryProvider`:
  - Optimize `getEntityRepository`
  - Added `getEntityRepositoryByType`.
- `EntityHandler`:
  - Added `getEntityHandlerByType` and `getEntityRepositoryByType`.
- `EntityHandlerProvider`:
  - Added `getEntityHandlerByType` and `getEntityRepositoryByType`.
- `clearPool`:
  - `clearPool` now also closes/disposes all elements in the pool.

## 1.2.15

- `ConditionSQLEncoder`:
  - `keyFieldToSQL`: fix resolution of class field to table column name.
  - Added `resolveFieldName`.
- `EntityStorage`:
  - Added `tryDeleteEntity` and `tryDeleteByID`.
- `MemorySQLAdapter` now check references constraint before delete.
- `PostgreSQLAdapter`: improved connection retry.
- Added `tryCallMapped` and `tryCall` utils.

## 1.2.14

- `SQLAdapter`:
  - Added option `generateTables`: will automatically generate the tables when initialized.
- `PostgreSQLAdapter`:
  - When update auto inserts (new entity with pre-defined ID), a fix of the primary key sequence is performed.

## 1.2.13

- `SQLGenerator`:
  - Added `normalizeColumnName`: now generates column names using underscore (from camel-case fields).
- `StringUtils`:
  - Added `toLowerCaseSimple` and `toLowerCaseUnderscore`.

## 1.2.12

- `MemorySQLAdapter`: check for unique fields.
- `PostgreSQLAdapter` and `MySQLAdapter`: handles unique field errors as `EntityFieldInvalid`.
- `EntityFieldInvalid`: improved error information (added `tableName` and `parentError`).

## 1.2.11

- `EntityHandler`: Fix `validateFieldValue` for sub-entities.

## 1.2.10

- Generate `CREATE TABLE` SQL with unique constraint (from `EntityField`). 

## 1.2.9

- Generate `CREATE TABLE` SQL using `EntityField` information.

## 1.2.8

- Add `EntityField`: annotation to inform if a field is `hidden`, `unique` and its limits (`minimum`,`maximum`).
- `EntityStorage`: now checks entity fields validity (`EntityField`).

## 1.2.7

- Split `bones_api_entity_adapter.dart` into `bones_api_entity_adapter_sql.dart`.
- `PostgreSQLAdapter`:
  - dialect: "PostgreSQL"
- `MySQLAdapter`:
  - dialect: "MySQL"
- `SQLGenerator`:
  - `generateCreateTableSQL`:
    - Added parameters `ifNotExists` and `sortColumns`. 
    - fix column generation for enum fields.
  - `generateFullCreateTableSQLs`: added parameters `withDate`, `ifNotExists` and `sortColumns`.
- `SQLAdapter` tests:
  - Now is creating tables using `generateFullCreateTableSQLs` (`MySQL` and `PostgreSQL`).

## 1.2.6

- Added `SQLBuilder` that is used to generate the entities `CREATE TABLE` SQLs.
- Added `SQLGenerator` that is capable to generate entities tables and relationships SQLs.
- Split `SQLAdapter` and `SQLAdapterCapability` into `DBAdapterCapability` and `DBAdapter`.
- `SQLAdapter`:
  - Added `generateCreateTableSQLs`, `generateFullCreateTableSQLs`, `generateEntityRepositoresCreateTableSQLs`.
- Added `DBEntityRepositoryProvider` and `SQLEntityRepositoryProvider`.
- statistics: ^1.0.21
- test: ^1.21.4
- dependency_validator: ^3.2.2

## 1.2.5

- sdk: '>=2.15.0 <3.0.0'
- petitparser: ^5.0.0
- hotreloader: ^3.0.5

## 1.2.4

- `SQLAdapter`:
  - Fix `extractSQLs`.
- `APITestConfigDBMemory`:
  - Now starts creating a `MemorySQLAdapter`.
- `APITestConfigDockerPostgreSQL`:
  - Fix `listTables` implementation.
- `APITestConfigDockerMySQL`:
  - Fix `listTables` implementation.

## 1.2.3

- `APIRootStarter`:
  - Added `isStopped`.
  - Improved documentation.
  - Improved tests.
- `APIRouteBuilder`:
  - `apiInfo` now also returns `APIRouteInfo` for method specific routes.
- `APITestConfig`:
  - Added `resolveSupported`, `isSupported`, `isUnsupported` and `unsupportedReason`. 
  - New `APITestConfigDockerDBSQL`: adding SQL methods for DB containers with SQL support.
- Better hierarchy of  `APITestConfig` implementations.
- `LoggerHandler`:
  - Exposed global function `logToConsole`.
  - Added `cancelLogToConsole`.
- Added library `bones_api_test_vm.dart`.
  - Exposes `resolveFreePort` (now uses a random approach to avoid collision between parallel tests).
- docker_commander: ^2.0.15

## 1.2.2

- Fix library names:
  - `bones_api_test`
  - `bones_api_test.mysql`.
  - `bones_api_test.postgres`.

## 1.2.1

- `EntityAccessor`: added `nameSimplified`.
- `LoggerHandler`:
  - `logToConsole`: avoid multiple listeners to the root logger.
- `APITestConfigDocker`: remove unnecessary call to `logToConsole()`.
- Fix imports at `bones_api_root_starter.dart`.

## 1.2.0

- Added `APIRootStarter` helper.
- Added `APITestConfig`: an `APIRoot` test helper.
- Added `APITestConfigDocker`, a base class for `Docker` database containers:
  - `APITestConfigDockerMySQL` (MySQL container)
  - `APITestConfigDockerPostgreSQL` (PostgreSQL container)
- `APIConfig`: now supports variables (%VAR_NAME%).
- `SQLAdapterCapability`: added capability `tableSQL`.
- `SQLAdapter`:
  - Added parameters `populateTables` and `populateSource` (previously present only for `MemorySQLAdapter`).
  - Added `populateTables` and `executeTableSQL` methods.
  - `generateInsertSQL`: fix issue when all values are null. 
- `MySQLAdapter` and `PostgreSQLAdapter`:
  - Improved automatic resolution of relationship tables.
- `MemorySQLAdapter`:
  - `populateFromSource` moved to `EntityRepositoryProvider` extension.
- `APIPlatform`:
  - `getProperty`: read a property from an "environment variable" (VM) or `window.location.href` (Browser).
- `APISession` and `APISessionSet`: moved to `bones_api_session.dart`.
- Change named parameter `caseInsensitive` to `caseSensitive` to follow `RegExp` parameters naming style.
- Split `bones_api_utils.dart` in multiple utils files:
  - `bones_api_utils_collections.dart`
  - `bones_api_utils_httpclient.dart`
  - `bones_api_utils_json.dart`
  - `bones_api_utils_timedmap.dart`
- docker_commander: ^2.0.14

## 1.1.34

- `MemorySQLAdapter`:
  - Consolidating tables after a transaction is finished, removing unnecessary history data. 
- map_history: ^1.0.2

## 1.1.33

- mysql1: ^0.20.0
- postgres: ^2.4.5
- lints: ^2.0.0
- coverage: ^1.3.2

## 1.1.32

- `MemorySQLAdapter`:
  - Using `MapHistory` for internal representation, to allow rollback of transactions.
  - `SQLAdapterCapability`:
    - `transactionAbort`: `true` (rollback support). 
- Tests for `SQLAdapter`:
  - Improve detection of `Docker` daemon and skipping of tests group when `Docker` is not running.
- map_history: ^1.0.1

## 1.1.31

- `EntityHandler`:
  - `castListNullable` and `castIterableNullable`. 
  - `castList`:
    better exception message when an element is null.
- `Condition`:
  Better resolution and matching of JSON collections and entities.
- `KeyCondition`:
   - Fix `_resolveValueEntityHandler` for `List` entities types.
- `MemorySQLAdapter`:
  - Fix `_normalizeEntityJSON`.

## 1.1.30

- `MemorySQLAdapter`:
  - Ensure that the stored data has only valid JSON values for the whole entity tree.
- `EntityRepository`:
  - Added `isOfEntityType`.

## 1.1.29

- `EntityRepository`:
  - Added `deleteEntity`, `deleteByID` and `deleteEntityCascade`.
- `EntityHandler`:
  - Renamed `isValidType` to `isValidEntityType`.
- shelf: ^1.3.1
- shelf_static: ^1.1.1
- reflection_factory: ^1.2.0
- postgres: ^2.4.4

## 1.1.28

- `EntitySource`:
  - Added `selectFirstByQuery`.
- Clean code.

## 1.1.27 

- `Initializable`:
  - `Initializable.initialize`:
    Now returns a `InitializationResult`, allow improved results and dependencies in the result.
  - Improve automatic detection of circular dependencies and avoid deadlocks.
  - Refactor of dependency chain analysis code.

## 1.1.26

- `Initializable`:
  - Moved code to `bones_api_initializable.dart`.
  - Initialization of circular dependencies:
    - Automatically identify initialization of circular dependencies.
    - "Fix" the asynchronous deadlock caused by wait of circular dependencies.

## 1.1.25

- `EntityRepositoryProvider`:
  - `storeAllFromJson`: ensure that operations are executed sequentially. 

## 1.1.24

- Improve populate of entities using ID as reference to sub entities fields.
- `EntitySource`:
  - Added `existsID`. 
- `SQLAdapter`:
  - Fixed storage (and update fallback) of entities with pre-defined IDs. 
- `MemorySQLAdapter`:
  - Fixed `count` with a condition.s 
- petitparser: ^4.4.0

## 1.1.23

- Small path for the last version.

## 1.1.22

- `MemorySQLAdapter`:
  - Fixed when comparing entities and IDs. 

## 1.1.21

- `Initializable`:
  - Now allows async initializations.
- `MethodReflectionExtension`:
  - `isAPIMethod` now accepts `FutureOr<APIResponse>`.
- `EntityRepository`:
  - Added `selectAll`.
- reflection_factory: ^1.1.2
- crypto: ^3.0.2
- shelf: ^1.3.0
- hotreloader: ^3.0.4
- args: ^2.3.1
- yaml: ^3.1.1

## 1.1.20

- `APIServer`:
  - Improve resolution of `APICredential` username.
- mercury_client: ^2.1.6

## 1.1.19

- `APIServer`:
  - Improved resolution of request payload.
- Added `decodeQueryStringParameters`, for full decoding of query string with single and multiple parameters. 

## 1.1.18

- `APIRoot`:
  - Added `callAuthenticate`.
- `APIRequest`:
  -  Added `credential` to constructors.

## 1.1.17

- `APIModuleProxy`:
  - ignoreParametersTypes: added type `APICredential` (should exist only in the implementation). 
- reflection_factory: ^1.1.0

## 1.1.16

- reflection_factory: ^1.0.29

## 1.1.15

- Improved GitHub CI.
- Added browser tests.
- mercury_client: ^2.1.5
- swiss_knife: ^3.1.0
- data_serializer: ^1.0.7

## 1.1.14

- `MemorySQLAdapter`: fix `nextID` when entities are stored with pre-defined IDs. 
- `EntityHandler`: Rename `idFieldsName` to `idFieldName`.

## 1.1.13

- `ClassReflectionEntityHandler`:
  - Improve `createFromMap`.
  - Compatibility with `JsonFieldAlias`.
- reflection_factory: ^1.0.28

## 1.1.12

- `SQLAdapter` (`PostgreSQL`, `MySQL` and in-memory):
  - Allow auto insert of new entities with explicit IDs. It was trying to update an entity that is not stored. 
- `MemorySQLAdapter`:
  - Fixed support for relationship tables.
  - Fixed isolation of internal data (memory) that was leaking through queries results.
  - Improved tests: now running same tests of `PostgreSQL` and `MySQL`.
- Better resolution of `EntityRepository` when multiple candidates are present.
- Added helpers: `deepCopy`, `deepCopyList`, `deepCopySet` and `deepCopyMap`.

## 1.1.11

- `Transaction`:
  - Queries now reuse already instantiated entities in the same transaction.
- Added `EntityCache` for entity instantiation from `Map` or JSON.
- `EntityRepository`:
  - Added `storeAllFromJson` and `storeFromJson`.
- `MemorySQLAdapter`:
  - Fixed relationships of `TableScheme` loaded by the memory SQLAdapter.  
- Fix update of sub-entities, that was being ignored.
- Improve error logging.
- reflection_factory: ^1.0.27

## 1.1.10

- Optimize relationship requests to resolve entities.
- `MemorySQLAdapter`: support of returned columns with alias name.

## 1.1.9

- Fix update SQL when a set value is null.

## 1.1.8

- `APIServer` and `APIModule`: improved error logging.
- statistics: ^1.0.20

## 1.1.7

- `APIModuleProxy`: ignoring `APIRequest` parameters.
- reflection_factory: ^1.0.25

## 1.1.6

- `APIServer`:
  - Improved CORES response (`OPTIONS` request).
- `APISecurity`:
  - Improved resolution of credential token and related username.
  - Improved tests.

## 1.1.5

- SQL:
  - Added: `numeric` type mapped to `Decimal`. 
- Fix JSON parsing of `Decimal` types.

## 1.1.4

- Integrate `Decimal` to entities, repositories, JSON and SQL.
- Improve `APIPlatform`.
- statistics: ^1.0.19

## 1.1.3

- `EntityHandler.resolveValueByType`:
  - Avoid `dev_compiler` bug https://github.com/dart-lang/sdk/issues/48631 when generating JS code.

## 1.1.2

- Added `ConditionIdIN`: to allow optimized selection of multiple IDs with one query.
- Added `EntityProvider` to all entity field resolution related operations, like `createFromMap` and `Json.decode`.
- Improve `APIModuleHttpProxy` response body decoding. 
- reflection_factory: ^1.0.24
- mercury_client: ^2.1.4

## 1.1.1

- Fix `MethodReflectionExtension.returnsAPIResponse`.

## 1.1.0

- Added `APIModuleProxy` and `APIModuleHttpProxy`.
- reflection_factory: ^1.0.23
- meta: ^1.7.0

## 1.0.39

- Added support to Let's Encrypt HTTPS certificates.
- `bones_api.dart` CLI:
  - Allow domain static files. 
- `APIRoot`:
  - `APILogger`: to allow logging of `APIRoot` events.
  - `APIRequestHandler`: for personalized request handlers.
  - New fields `preApiRequestHandlers` and `posApiRequestHandlers`.
- Fix `SQLAdapter.generateInsertRelationshipSQLs`.
- Added test tag: `slow`
- shelf_static: ^1.1.0
- shelf_letsencrypt: ^1.0.0
- dart_spawner: ^1.0.6
- data_serializer: ^1.0.6
- mercury_client: ^2.1.3
- build_verify: ^3.0.0
- path: ^1.8.1
- sdk: '>=2.14.0 <3.0.0'

## 1.0.38

- Fix references and naming: `postgre` to `postgres`.
- `APIServer`: added support for `Gzip` encoding, through package `shelf_gzip`.
- shelf_gzip: ^4.0.0
- reflection_factory: ^1.0.21
- data_serializer: ^1.0.3

## 1.0.37

- Added support to `Condition` operator `=~` (`IN`).
- Added support to SQL operator `IN`.
- postgres: ^2.4.3
- test: ^1.19.5
- dependency_validator: ^3.1.2

## 1.0.36

- `TypeParser` and `TypeInfo` moved to package `reflection_factory`.
- reflection_factory: ^1.0.20

## 1.0.35

- Fix `TypeInfo`:
  - Now `TypeInfo` handles `Type` comparison in a special way (to keep consistence between VM and JS/Web).    

## 1.0.34

- Improved `EntityHandler` resolution of fields while creating instances from `Map`.
- reflection_factory: ^1.0.19

## 1.0.33

- `Entity` & `EntityHandler`:
  - Added support for enums.
- Added `enumToName` and `enumFromName`
- reflection_factory: ^1.0.18

## 1.0.32

- `Json`:
  - Integrated with `reflection_factory` `JsonCodec`.
- `FieldsFromMap.getFieldsValuesFromMap`: added parameter `includeAbsentFields`.
- `isAPIMethod`: now ignores methods declared by `APIModule`, since `reflection_factory` now supports supper classes.
- reflection_factory: ^1.0.17
- postgres: ^2.4.2
- build_runner: ^2.1.5
- test: ^1.19.3

## 1.0.31

- Added `APIServer.apiInfoURL`.
- Updated `bones_api_template.tar.gz`.
- CLI `serve`: fix an issue when mixing parameters `-b` and `-r`. 

## 1.0.30

- `Json.toJson`:
  - Added parameters: `removeNullFields` and `entityHandlerProvider`.
  - Fixed application of `removeField` and `maskField` over an entity.

## 1.0.29

- Improved `Json.toJson`.
- Added field `APIAuthentication.data`.
- `APISecurity`: added `getAuthenticationData`.

## 1.0.28

- Added `API-INFO` path: describes the API routes.

## 1.0.27

- Improved resolution of `ClassReflectionEntityHandler`.
- Extension:
  - `ReflectionFactory.createFromMap`.
  - `ClassReflection.createFromMap`.
- async_extension: ^1.0.9
- reflection_factory: ^1.0.16

## 1.0.26

- Added `APICredential`, `APIPassword` and `APISecurity`.
- Routes now can have `APIRouteRule` annotations.
- `EntityHandler`: now using also using sibling reflections to resolve.
- `DataTime`: `toJson` now converts to a `UTC` string.
- Added `MapMultiValueExtension`.
- Updated `bones_api_template.tar.gz`.
- reflection_factory: ^1.0.14
- crypto: ^3.0.1

## 1.0.25

- Update template: `lib/src/template/bones_api_template.tar.gz`

## 1.0.24

- `TableFieldReference` and `TableFieldReference` now also have the fields type.
- `SchemeProvider` now can resolve an entity ID.
- Fix `Condition` value when an entity is passed or referenced.

## 1.0.23

- `Transaction`:
  - Added `abort` to cancel the current executing transaction.
  - Better error handling. 
- Error Zone:
  - `runErrorZone` transformed into `createErrorZone` and an extension with `runGuardedAsync` and `asyncTry`.
- `executeWithPool`: added `validator` parameter.
- async_extension: ^1.0.8

## 1.0.22

- `Condition`:
  - Improved subfield match.
- `SQL`:
  - Allow `Condition` with fields that are a relationship table. 
- `MySQLAdapter`: 
  - Using `sqlElementQuote` "`" to avoid issues with reserved words.

## 1.0.21

- Better handling of route parameters with `null` and empty values.
- Improve example and `README.md`.
- mercury_client: ^2.1.1

## 1.0.20

- `APIRouteBuilder`:
  - Better conversion of parameters types.
  - Payload only for parameter of type `Uint8List`.
- `APIServer`:
  - Better handling of errors of async payloads (`Future` resolution). 

## 1.0.19

- Improved `SQLEntityRepository` tests.
- Fixed `MemorySQLAdapter`:
  - Ensure that relationships entries are unique.
  - Update previous entity fields.
- Improved tests tags: `version`, `docker` and `build`.

## 1.0.18

- `APIResponseStatus`:
  - Added `BAD_REQUEST`.
- Added `InstanceTracker` to track entities fields changes.
- `EntityRepository`:
  - tracking entity fields changes.
- SQL:
  - Fix update syntax.
  - Improved `UPDATE` to set only modified fields.

## 1.0.17

- Optimize imports.
- Fix wrong import, that was preventing to use in JS/Browser platforms.

## 1.0.16

- Better handling of `APIServer` errors and logging.
- Added `runErrorZone` helper.
- Added logging for entity operations errors.
- reflection_factory: ^1.0.13

## 1.0.15

- `EntityHandler`:
  - `resolveValueByType` now can select an entity by its ID when necessary.
- `ClassReflectionEntityHandler`:
  - Fixed `fieldsTypes` and `findIdFieldName`, to ignore fields that are final or doesn't have a setter.
  - Fixed use of `reflection` to ensure that current object is used.
- Improved tests to run `Entity` tests repositories with reflection and without reflection.
- reflection_factory: ^1.0.12

## 1.0.14

- Added `SQLAdapter` for `MySQL`.
- SQL: 
  - Improve generated SQL, to adapt to different dialects.
  - Allow generation of SQL with only positional parameters (needed for MySQL).
  - Improve return of DELETE, to circumvent SQL dialects without `RETURNNG` and `OUTPUT`.
  - Improved supported types.
- mysql1: ^0.19.2
- docker_commander: ^2.0.13 

## 1.0.13

- Added `TypeInfo` to represent better types with generics.
- Added `TableRelationshipReference` for use in `TableScheme`.
- Added `TimedMap` to help with timed caches.
- Added `KeyConditionIN` and `KeyConditionNotIN`.
- Entities:
  - Added support to relationship fields.
  - Added support for List fields pointing to another entity.
- `SQLEntityRepository`:
  - Added support to UPDATE.
  - Added support to relationship tables.

## 1.0.12

- CLI:
  - Added option `--build` to automatically build reflection files when detected by inspector.
  - Added commands:
    - `create`: creates a `bones_api` backend project tree.
    - `info`: show information about the `bones_api` backend project template.
- reflection_factory: ^1.0.10
- project_template: ^1.0.2
- resource_portable: ^3.0.0

## 1.0.11

- `APIRequest`:
  - Added `scheme`, `requesterSource` and `_requesterAddress`.
- `APIResponse`:
  - Added metrics support (used to generate `Server-Timing` headers). 
  - Added `setCORS`.
- Added `TypeParser`, for lenient parsing of basic Dart types.
- Entities:
  - Better automatic conversion of types when setting entities fields.
  - Added support for transactions.
- Repositories:
  - Added `limit` support for queries.
  - Better resolution of correct `EntityRepository` and `EntityHandler` for a type while loading it.
  - Better resolution of sub-entities in fields.
- Improved tests:
  - Using Docker container to test PostgreSQL adapter.
- async_extension: ^1.0.7
- reflection_factory: ^1.0.8
- docker_commander: ^2.0.12

## 1.0.10

- `TableScheme`:
  - Added `getFieldsValues` and `getFieldValue`.
- `EntityHandler`: optimized fiel resolution on `setFieldsFromMap`.
- Improved dartdoc references.
- Improved tests.

## 1.0.9

- `apiMethod` now can receive an `APIRequest` parameter while receiving other normal parameters.
- `PostgreSQLAdapter`: correctly resolving `idFieldName` by primary key column.
- Added test to ensure that `APIRoot.VERSION` is compatible with `pubspec.yaml`.
- Added test that uses reflection.
- Added `build_verify` test.
- reflection_factory: ^1.0.7

## 1.0.8

- Added `APIConfig`:
  - CLI now accepts a `--config` option. 
- Rename `Data` classes to `Entity`.
- Added `MemorySQLAdapter`.
- Added `TableScheme` to help `ConditionEncoder`:
  - SQL now can perform inner join:
    - Example Condition: ` address.state = "NY" `
- Improved `ConditionID` encoding:
  - ID field name (primary key) can be resolved for each table.
  - `#ID` can be used to point to the primary key field/column.
- `APIRepository` & `EntityRepository`:
  - Added delete operation.
- `EntityHandler` now handles better fields that points
  to other entities.
- Improved tests.
- async_extension: ^1.0.5
- reflection_factory: ^1.0.6
- yaml: ^3.1.0
- yaml_writer: ^1.0.1
- mercury_client: ^2.1.0

## 1.0.7

- Added `APIPayload.payloadFileExtension`.
- Added `ConditionEncoder`, `ConditionSQLEncoder`.
- Improved Data & Entity framework:
  - Added `SQLDatabaseAdapter` and `PostgreAdapter`.
  - Added `DataRepositorySQL`.
- Added DB Adapter for PostgreSQL.
- APIServer:
  - Better auto MIME Type resolution.
- Now API methods can return `FutureOr<APIResponse>`.
- mime: ^1.0.0

## 1.0.6

- CLI Hot Reload fixed:
  - Avoid reload of main Isolate (bones_api CLI),
    since API is spawned in its own Isolate.
- `DataEntity`:
  - Added `fieldsNames`.
- `DataHandlerProvider`:
  - Fixed `getDataHandler`.
- Added `EntityDataHandler` and `DataRepositoryProvider`.

## 1.0.5

- Added integration with `ReflectionFactory`.
  - Routes can be configured using a `reflection` object. 
- `APIServer`:
  - Added support to Dart VM Hot Reload.
- CLI `bones_api`:
  - Added flag `--hotreload` to serve the API with Hot Reload enabled.  
- Added `DataEntity` and `DataHandler` framework
- Added `Condition`:
  - Allow queries using a syntax similar to Dart.
- New `APIRepository`, to allow database agnostic integration.
- dart_spawner: ^1.0.5
- reflection_factory: ^1.0.4
- args: ^2.2.0 
- petitparser: ^4.2.0
- hotreloader: ^3.0.1
- logging: ^1.0.1
- collection: ^1.15.0
- lints: ^1.0.1

## 1.0.4

- CLI `bones_api`:
  - Added command `console`.
  - Command `serve`: added header `Content-Type`.
- Added `Arguments` tool.
- Added `APIRequest.fromArgs` and `APIRequest.fromArgsLine`.
- Added `APIRequest`/`APIResponse` `payloadMimeType`.

## 1.0.3

- `APIServer`:
  - Added `create` and `run` helpers.

## 1.0.2

- `APIServer`:
  - Add `isStopped` and `waitStopped()`.
  - Removed `isClosed`.
- Fix `PATCH` method.
- CLI:
  - Improved serve console logging.
- Using `dart_spawner` to spawn/run an `API`.
- dart_spawner: ^1.0.2
- Removed `yaml: ^3.1.0`

## 1.0.1

- Improve documentation.
- Fix typo.

## 1.0.0

- CLI: `bones_api` with `serve` command.
- Initial version.
