import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:args_simple/args_simple_io.dart';
import 'package:async_extension/async_extension.dart';
import 'package:brotli_fast/brotli_fast.dart'
    show BrotliErrorCode, BrotliException;
import 'package:collection/collection.dart';
import 'package:logging/logging.dart' as logging;
import 'package:meta/meta.dart' show visibleForTesting;
import 'package:mime/mime.dart';
import 'package:path/path.dart' as pack_path;
import 'package:reflection_factory/reflection_factory.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_letsencrypt/shelf_letsencrypt.dart';
import 'package:shelf_static/shelf_static.dart';
import 'package:statistics/statistics.dart' hide IterableIntExtension;
import 'package:swiss_knife/swiss_knife.dart';

import 'bones_api_authentication.dart';
import 'bones_api_base.dart';
import 'bones_api_config.dart';
import 'bones_api_entity_db.dart';
import 'bones_api_extension.dart';
import 'bones_api_hotreload.dart';
import 'bones_api_logging.dart';
import 'bones_api_server_aliases.dart';
import 'bones_api_server_cache.dart';
import 'bones_api_session.dart';
import 'bones_api_types.dart';
import 'bones_api_utils.dart';
import 'bones_api_utils_compression.dart';
import 'bones_api_utils_httpclient.dart';
import 'bones_api_utils_isolate.dart';
import 'bones_api_utils_json.dart';
import 'bones_api_utils_sink.dart';

final _log = logging.Logger('APIServer');

/// A request body as resolved by `APIServer._resolvePayload`: the decoded
/// [payload] and its [mimeType] (both `null` when a JSON body is empty or
/// fails to decode), and the body [bytes] exactly as received, kept for
/// [APIRequest.payloadBytes] even when decoding fails.
typedef _ResolvedPayload = ({
  MimeType? mimeType,
  Object? payload,
  Uint8List bytes,
});

final _logLetsEncrypt = logging.Logger('LetsEncrypt');

/// The cross-origin configuration of an [APIServer].
///
/// Configured at the `cross_origin` entry of the [APIConfig], split by the
/// kind of response it applies to, mirroring the `cache` entry:
///
/// ```yaml
/// cross_origin:
///   api:
///     allow_origin: ''
///     allow_credentials: true
///   static_files:
///     opener_policy: 'same-origin-allow-popups'
/// ```
///
/// The two groups never apply to the same response: static files are served
/// without `CORS` headers, and the cross-origin isolation policies are
/// document headers, meaningless on an API payload.
class APICrossOriginConfig {
  /// The `CORS` configuration of API responses. See [APICORSConfig].
  final APICORSConfig api;

  /// The cross-origin isolation policies of static file responses.
  /// See [APICrossOriginPolicies].
  final APICrossOriginPolicies staticFiles;

  APICrossOriginConfig({
    APICORSConfig? api,
    APICrossOriginPolicies? staticFiles,
  }) : api = api ?? APICORSConfig(),
       staticFiles = staticFiles ?? APICrossOriginPolicies();

  /// Resolves from the `cross_origin` entry of [apiConfig], overridden by the
  /// command-line options in [args].
  factory APICrossOriginConfig.resolve({
    APIConfig? apiConfig,
    ArgsSimple? args,
  }) => APICrossOriginConfig(
    api: APICORSConfig.resolve(apiConfig: apiConfig, args: args),
    staticFiles: APICrossOriginPolicies.resolve(
      apiConfig: apiConfig,
      args: args,
    ),
  );

  Map<String, dynamic> toJson() => {
    'api': api.toJson(),
    'static_files': staticFiles.toJson(),
  };

  factory APICrossOriginConfig.fromJson(Map json) => APICrossOriginConfig(
    api: json['api'] is Map ? APICORSConfig.fromJson(json['api']) : null,
    staticFiles: json['static_files'] is Map
        ? APICrossOriginPolicies.fromJson(json['static_files'])
        : null,
  );

  @override
  String toString() =>
      'APICrossOriginConfig{api: $api, staticFiles: $staticFiles}';
}

/// The `CORS` (Cross-Origin Resource Sharing) configuration of API responses.
///
/// Configured at `cross_origin/api`. See [APICrossOriginConfig].
class APICORSConfig {
  /// The allowed origins (`Access-Control-Allow-Origin`).
  ///
  /// - Empty (the default): the request `Origin` is reflected, preserving the
  ///   behavior of servers configured before this entry existed.
  /// - Not empty: an allowlist. The request `Origin` is reflected only when it
  ///   matches an entry, otherwise no `Access-Control-Allow-Origin` is sent and
  ///   the browser blocks the cross-origin read. An entry `*` allows any origin.
  ///
  /// Note that reflecting any origin together with [allowCredentials] lets any
  /// site perform credentialed calls to this API and read the responses: the
  /// browser only rejects that pairing for a literal `*`. An allowlist here is
  /// the fix.
  final List<String> allowOrigin;

  /// The `Access-Control-Allow-Methods` value. Empty omits the header.
  final List<String> allowMethods;

  /// The `Access-Control-Allow-Headers` value. Empty omits the header.
  /// See [localhostAllowHeaders].
  final List<String> allowHeaders;

  /// The `Access-Control-Allow-Credentials` value.
  final bool allowCredentials;

  /// The `Access-Control-Expose-Headers` value. Empty omits the header.
  final List<String> exposeHeaders;

  /// The `Access-Control-Max-Age` value, in seconds, allowing the browser to
  /// cache a preflight and skip an `OPTIONS` round-trip per cross-origin call.
  /// Only sent on `OPTIONS` responses. Zero (the default) omits the header.
  final int maxAge;

  /// If `true` (the default) sends `Vary: Origin`.
  ///
  /// [allowOrigin] reflects the request `Origin`, so without this a shared
  /// cache may serve one origin's `Access-Control-Allow-Origin` to another.
  final bool varyOrigin;

  APICORSConfig({
    Object? allowOrigin,
    Object? allowMethods,
    Object? allowHeaders,
    bool? allowCredentials,
    Object? exposeHeaders,
    int? maxAge,
    bool? varyOrigin,
  }) : allowOrigin = parseHeaderList(allowOrigin, const []),
       allowMethods = parseHeaderList(allowMethods, defaultAllowMethods),
       allowHeaders = parseHeaderList(allowHeaders, defaultAllowHeaders),
       allowCredentials = allowCredentials ?? true,
       exposeHeaders = parseHeaderList(exposeHeaders, defaultExposeHeaders),
       maxAge = maxAge ?? 0,
       varyOrigin = varyOrigin ?? true;

  /// The default value for [allowMethods].
  static const List<String> defaultAllowMethods = [
    'GET',
    'HEAD',
    'PUT',
    'POST',
    'PATCH',
    'DELETE',
    'OPTIONS',
  ];

  /// The default value for [allowHeaders].
  static const List<String> defaultAllowHeaders = [
    'Content-Type',
    'Access-Control-Allow-Headers',
    'Authorization',
  ];

  /// Extra [allowHeaders] sent only to `localhost` origins: the Dart
  /// development server (`webdev`) sends an `x-ijt` header.
  static const List<String> localhostAllowHeaders = ['x-ijt'];

  /// The default value for [exposeHeaders].
  static const List<String> defaultExposeHeaders = [
    'Content-Length',
    'Content-Type',
    'Last-Modified',
    APIServer.headerXAccessToken,
    APIServer.headerXAccessTokenExpiration,
  ];

  /// Resolves from the `cross_origin/api` entry of [apiConfig], overridden by
  /// the command-line options in [args].
  factory APICORSConfig.resolve({APIConfig? apiConfig, ArgsSimple? args}) {
    Object? opt(String argKey, String configKey) =>
        args?.optionAsString(argKey) ??
        apiConfig?.getPath('cross_origin', 'api', configKey);

    return APICORSConfig(
      allowOrigin: opt('cross-origin-api-allow-origin', 'allow_origin'),
      allowMethods: opt('cross-origin-api-allow-methods', 'allow_methods'),
      allowHeaders: opt('cross-origin-api-allow-headers', 'allow_headers'),
      allowCredentials: parseBool(
        opt('cross-origin-api-allow-credentials', 'allow_credentials'),
      ),
      exposeHeaders: opt('cross-origin-api-expose-headers', 'expose_headers'),
      maxAge: parseMaxAge(opt('cross-origin-api-max-age', 'max_age')),
      varyOrigin: parseBool(opt('cross-origin-api-vary-origin', 'vary_origin')),
    );
  }

  /// Parses a header list [value], accepting a [List] or a comma separated
  /// [String]. Returns [def] for a `null` [value], and an empty list for an
  /// explicitly empty [value].
  static List<String> parseHeaderList(Object? value, List<String> def) {
    if (value == null) return def;

    if (value is Iterable) {
      return value
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }

    return value
        .toString()
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  /// Parses a [maxAge] value, accepting an [int] or a [String].
  static int? parseMaxAge(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString().trim());
  }

  /// Normalizes an [origin] for comparison: lower-case and without a
  /// trailing `/` (added by [APIServer.getOrigin] when a request has no
  /// `Origin` header).
  static String normalizeOrigin(String origin) {
    origin = origin.trim().toLowerCase();
    while (origin.endsWith('/')) {
      origin = origin.substring(0, origin.length - 1);
    }
    return origin;
  }

  /// Returns `true` if [origin] is a `localhost` origin.
  static bool isLocalhostOrigin(String origin) =>
      origin.contains("://localhost:") ||
      origin.contains("://127.0.0.1:") ||
      origin.contains("://::1");

  /// Resolves the `Access-Control-Allow-Origin` value for [origin], or `null`
  /// when [origin] is not allowed and no header should be sent.
  String? resolveAllowOrigin(String origin) {
    if (origin.isEmpty) {
      return allowOrigin.isEmpty ? '*' : null;
    }

    if (allowOrigin.isEmpty) return origin;

    var o = normalizeOrigin(origin);

    var allowed = allowOrigin.any((e) => e == '*' || normalizeOrigin(e) == o);

    return allowed ? origin : null;
  }

  /// Resolves the `Access-Control-Allow-Headers` value for [origin],
  /// appending [localhostAllowHeaders] for a `localhost` origin.
  List<String> resolveAllowHeaders(String origin) {
    if (allowHeaders.isEmpty || !isLocalhostOrigin(origin)) return allowHeaders;

    var extra = localhostAllowHeaders.where((e) => !allowHeaders.contains(e));
    if (extra.isEmpty) return allowHeaders;

    return [...allowHeaders, ...extra];
  }

  Map<String, dynamic> toJson() => {
    'allow_origin': allowOrigin,
    'allow_methods': allowMethods,
    'allow_headers': allowHeaders,
    'allow_credentials': allowCredentials,
    'expose_headers': exposeHeaders,
    'max_age': maxAge,
    'vary_origin': varyOrigin,
  };

  factory APICORSConfig.fromJson(Map json) => APICORSConfig(
    allowOrigin: json['allow_origin'],
    allowMethods: json['allow_methods'],
    allowHeaders: json['allow_headers'],
    allowCredentials: parseBool(json['allow_credentials']),
    exposeHeaders: json['expose_headers'],
    maxAge: parseMaxAge(json['max_age']),
    varyOrigin: parseBool(json['vary_origin']),
  );

  @override
  String toString() => 'APICORSConfig${toJson()}';
}

/// The cross-origin isolation policies of static file responses.
///
/// Configured at `cross_origin/static_files`. See [APICrossOriginConfig].
///
/// Every policy accepts `none` (or an empty value) to omit its header.
class APICrossOriginPolicies {
  /// The `Cross-Origin-Opener-Policy` (COOP) header, sent only for `text/html`
  /// responses, since COOP applies to top-level documents.
  ///
  /// Defaults to [defaultOpenerPolicy].
  final String openerPolicy;

  /// The `Cross-Origin-Embedder-Policy` (COEP) header, sent only for
  /// `text/html` responses. Disabled by default.
  ///
  /// Enabling `require-corp` blocks every cross-origin subresource that does
  /// not opt in via `CORP`/`CORS`, so it should only be enabled by a document
  /// that needs cross-origin isolation (e.g. for `SharedArrayBuffer`).
  final String embedderPolicy;

  /// The `Cross-Origin-Resource-Policy` (CORP) header, sent for every static
  /// file response, since CORP is a per-resource header. Disabled by default.
  ///
  /// `same-site` or `same-origin` prevents other sites from embedding or
  /// reading these files.
  final String resourcePolicy;

  APICrossOriginPolicies({
    Object? openerPolicy,
    Object? embedderPolicy,
    Object? resourcePolicy,
  }) : openerPolicy = normalizePolicy(openerPolicy, defaultOpenerPolicy),
       embedderPolicy = normalizePolicy(embedderPolicy, defaultEmbedderPolicy),
       resourcePolicy = normalizePolicy(resourcePolicy, defaultResourcePolicy);

  /// The `Cross-Origin-Opener-Policy` header name.
  static const String headerOpenerPolicy = 'Cross-Origin-Opener-Policy';

  /// The `Cross-Origin-Embedder-Policy` header name.
  static const String headerEmbedderPolicy = 'Cross-Origin-Embedder-Policy';

  /// The `Cross-Origin-Resource-Policy` header name.
  static const String headerResourcePolicy = 'Cross-Origin-Resource-Policy';

  /// The default value for [openerPolicy]: `same-origin-allow-popups`.
  ///
  /// Severs the opener relationship with a cross-origin document that opened
  /// this one (the isolation of `same-origin`), while still allowing the popups
  /// *this* document opens to keep a handle back to it. That is what
  /// popup-based sign-in flows need (Sign in with Google, OAuth popups): the
  /// popup reports its result by calling back into its opener.
  ///
  /// A document served by this server that is itself opened as a *cross-origin*
  /// popup and calls `window.opener` (an OAuth callback landing page) must
  /// disable this with `none`.
  static const String defaultOpenerPolicy = 'same-origin-allow-popups';

  /// The default value for [embedderPolicy]: disabled.
  static const String defaultEmbedderPolicy = '';

  /// The default value for [resourcePolicy]: disabled.
  static const String defaultResourcePolicy = '';

  /// Resolves from the `cross_origin/static_files` entry of [apiConfig],
  /// overridden by the command-line options in [args].
  factory APICrossOriginPolicies.resolve({
    APIConfig? apiConfig,
    ArgsSimple? args,
  }) {
    Object? opt(String argKey, String configKey) =>
        args?.optionAsString(argKey) ??
        apiConfig?.getPath('cross_origin', 'static_files', configKey);

    return APICrossOriginPolicies(
      openerPolicy: opt(
        'cross-origin-static-files-opener-policy',
        'opener_policy',
      ),
      embedderPolicy: opt(
        'cross-origin-static-files-embedder-policy',
        'embedder_policy',
      ),
      resourcePolicy: opt(
        'cross-origin-static-files-resource-policy',
        'resource_policy',
      ),
    );
  }

  /// Normalizes a policy [value]: `null` resolves to [def], while an empty
  /// value or the `none` sentinel resolves to `''`, omitting the header.
  static String normalizePolicy(Object? value, String def) {
    if (value == null) return def;

    var s = value.toString().trim();
    if (s.isEmpty || equalsIgnoreAsciiCase(s, 'none')) return '';

    return s;
  }

  Map<String, dynamic> toJson() => {
    'opener_policy': openerPolicy,
    'embedder_policy': embedderPolicy,
    'resource_policy': resourcePolicy,
  };

  factory APICrossOriginPolicies.fromJson(Map json) => APICrossOriginPolicies(
    openerPolicy: json['opener_policy'],
    embedderPolicy: json['embedder_policy'],
    resourcePolicy: json['resource_policy'],
  );

  @override
  String toString() => 'APICrossOriginPolicies${toJson()}';
}

/// API Server Config.
class APIServerConfig {
  final bool development;

  /// The bind address of this server.
  final String address;

  /// The listen port of this server (HTTP).
  final int port;

  /// The listen secure port of this server (HTTPS).
  final int securePort;

  /// If `true` enabled Let's Encrypt.
  ///
  /// - See [LetsEncrypt].
  final bool letsEncrypt;

  /// The Let's Encrypt certificates [Directory].
  ///
  /// - See [LetsEncrypt].
  final Directory? letsEncryptDirectory;

  /// If `true` runs Let's Encrypt in production mode.
  final bool letsEncryptProduction;

  /// If `true` allows the request of Let's Encrypt certificates.
  final bool allowRequestLetsEncryptCertificate;

  /// The name of this server.
  ///
  /// This is used for the `server` header.
  final String name;

  /// The version of this server.
  ///
  /// This is used for the `server` header.
  final String version;

  /// If `true` enables Hot Reload ([APIHotReload.enable]).
  final bool hotReload;

  /// The domains root directories.
  final Map<Pattern, Directory> domainsRoots;

  /// Returns a list of domains at [domainsRoots] keys (non [RegExp] entries).
  List<String> get domains => domainsRoots.keys.whereType<String>().toList();

  /// If `true` the server will use/generate a `SESSIONID` for each request.
  /// If `false` will ignore any `SESSIONID` cookie (useful to comply with cookieless servers).
  /// - If [cookieless] is `true` `SESSIONID` is disabled.
  final bool useSessionID;

  /// The number of [APIServerWorker] instances to spawn.
  /// - If [totalWorkers] is equal to 1, it will execute 1 [APIServerWorker] in the current [Isolate].
  /// - If [totalWorkers] is greater than 1, it will execute multiple [APIServerWorker] instances in new [Isolate]s.
  /// - The [totalWorkers] will be set in the range of 1 to 100.
  final int totalWorkers;

  /// If `true` will remove any `Set-Cookie` or `Cookie` header.
  ///
  /// See [useSessionID].
  final bool cookieless;

  /// The `cache-control` header for API responses.
  final String apiCacheControl;

  /// The `cache-control` header for static files.
  final String staticFilesCacheControl;

  /// The `cache-control` for long-lived static files.
  /// See [longLivedStaticFilesCached].
  final String longLivedStaticFilesCacheControl;

  /// Patterns of files using [longLivedStaticFilesCacheControl].
  /// See [staticFilesCacheControl].
  final List<Pattern> longLivedStaticFilesCached;

  /// The default value for [apiCacheControl].
  static const String defaultApiCacheControl =
      'private, no-transform, must-revalidate, max-age=0, no-store, no-cache';

  /// The default value for [staticFilesCacheControl]:
  /// - `private`: Cached only by the browser, not shared caches (e.g., CDN).
  /// - `no-transform`: Prevents proxies from modifying the response.
  /// - `max-age=60`: Fresh for 60 seconds.
  /// - `stale-while-revalidate=600`: Serve stale content for up to 10 minutes while revalidating.
  /// - `stale-if-error=1200`: Serve stale content for up to 20 minutes if there's a fetch error.
  static const String defaultStaticFilesCacheControl =
      'private, no-transform, max-age=60, stale-while-revalidate=600, stale-if-error=1200';

  /// The default value for [longLivedStaticFilesCacheControl]:
  /// - `private`: Cached only by the browser.
  /// - `max-age=86400`: Fresh for 1 hour.
  /// - `stale-while-revalidate=2592000`: Serve stale content for up to 30 days while revalidating.
  /// - `stale-if-error=2592000`: Serve stale content for up to 30 days if there's a fetch error.
  static const String defaultLongLivedStaticFilesCacheControl =
      'private, max-age=3600, stale-while-revalidate=2592000, stale-if-error=2592000';

  /// Default list of patterns for files that should use [defaultLongLivedStaticFilesCacheControl].
  ///
  /// Optimized for PWA setups where the API server delivers both API responses and static assets
  /// required for application startup.
  ///
  /// These files are either:
  /// - Infrequently updated and suitable for long-lived caching.
  /// - Critical for the offline bootstrap of PWA apps, before the Service Worker takes control and can serve cached content.
  ///
  /// Examples:
  /// - `'/'`: PWA entry point.
  /// - `'/index.html'`: Main HTML shell.
  /// - `'/pwa_sw.js'`: Service Worker script.
  static const List<Pattern> defaultLongLivedStaticFilesCached = [
    '/',
    '/index.html',
    '/styles.css',
    '/pwa_sw.js',
  ];

  /// The cross-origin configuration: the `CORS` headers of API responses and
  /// the cross-origin isolation headers of static file responses.
  ///
  /// See [APICrossOriginConfig] and the `cross_origin` [APIConfig] entry.
  final APICrossOriginConfig crossOrigin;

  /// If `true` will cache static files. Default: true
  final bool cacheStaticFilesResponses;

  /// The maximum memory size (in bytes) for storing all cached [Response]s. Default: 50M
  final int staticFilesCacheMaxMemorySize;

  /// The maximum `Content-Length` (in bytes) allowed for a cached [Response]. Default: 10M
  final int staticFilesCacheMaxContentLength;

  /// The maximum allowed request payload size in bytes.
  ///
  /// If set, any request with a payload larger than this value will be
  /// rejected with a 500 Bad Request response.
  ///
  /// Default: null (no size limit).
  final int? maxPayloadLength;

  /// Whether to decompress the request payload if it is compressed using
  /// a supported `Content-Encoding` (gzip, deflate or br).
  ///
  /// If `true`, the payload will be automatically decompressed before processing.
  /// If `false`, compressed payloads will be left as-is.
  ///
  /// Default: false.
  final bool decompressPayload;

  /// The `Content-Encoding`s used to compress the responses, in order of
  /// preference. Each response uses the best one accepted by the
  /// request's `Accept-Encoding` header.
  ///
  /// An empty list disables the response compression.
  ///
  /// Default: [APIContentEncoding.defaultEncodings] (`br`, `gzip`).
  final List<APIContentEncoding> compressionEncodings;

  /// The Brotli quality (`0` to `11`) for the API responses and the
  /// non-cached static files. Cached static files use at least `9`.
  ///
  /// Default: [APIBrotli.defaultQuality] (`5`).
  final int brotliQuality;

  /// The [APIResponseCompression] for the API responses.
  APIResponseCompression get responseCompression => APIResponseCompression(
    encodings: compressionEncodings,
    brotliQuality: brotliQuality,
  );

  /// If `true` log messages to [stdout] (console).
  late final bool logToConsole;

  /// If `false` disables log flush queue.
  /// - See [LoggerHandler.disableLogQueue()]
  /// - Useful while debugging.
  late final bool logQueue;

  /// A forced delay in each server response.
  /// Only active if [development] is `true`.
  final Duration? serverResponseDelay;

  /// The [APIConfig] of the [APIRoot].
  final APIConfig? apiConfig;

  /// All the parsed arguments, using [ArgsSimple].
  final ArgsSimple args;

  APIServerConfig({
    bool? development,
    String? name,
    String? version,
    String? address,
    int? port,
    int? securePort,
    Object? documentRoot,
    Object? domains,
    Object? letsEncryptDirectory,
    this.letsEncrypt = false,
    bool? letsEncryptProduction,
    bool? allowRequestLetsEncryptCertificate,
    this.hotReload = false,
    int? totalWorkers = 1,
    bool? cookieless,
    bool? useSessionID,
    String? apiCacheControl,
    String? staticFilesCacheControl,
    String? longLivedStaticFilesCacheControl,
    Object? longLivedStaticFilesCached,
    APICrossOriginConfig? crossOrigin,
    bool? cacheStaticFilesResponses,
    int? staticFilesCacheMaxMemorySize,
    int? staticFilesCacheMaxContentLength,
    int? maxPayloadLength,
    bool? decompressPayload,
    Object? compressionEncodings,
    int? brotliQuality,
    this.apiConfig,
    bool? logToConsole,
    bool? logQueue,
    this.serverResponseDelay,
    Object? args,
  }) : development = development ?? false,
       name = name != null && name.trim().isNotEmpty ? name : 'Bones_API',
       version = version != null && version.trim().isNotEmpty
           ? version
           : BonesAPI.VERSION,
       address = normalizeAddress(address, apiConfig: apiConfig),
       port = resolvePort(port, apiConfig: apiConfig),
       securePort = resolveSecurePort(
         securePort,
         apiConfig: apiConfig,
         letsEncrypt: letsEncrypt,
       ),
       domainsRoots = parseDomains(
         domains,
         apiConfig: apiConfig,
         documentRoot: documentRoot,
         checkDirectoryExistence: true,
       ),
       letsEncryptProduction = resolveLetsEncryptProduction(
         letsEncryptProduction,
         apiConfig: apiConfig,
       ),
       allowRequestLetsEncryptCertificate =
           resolveAllowRequestLetsEncryptCertificate(
             allowRequestLetsEncryptCertificate,
             apiConfig: apiConfig,
           ),
       letsEncryptDirectory = resolveLetsEncryptDirectory(
         letsEncryptDirectory,
         apiConfig: apiConfig,
         letsEncrypt: letsEncrypt,
       ),
       apiCacheControl = normalizeHeaderValue(
         apiCacheControl,
         defaultApiCacheControl,
         apiConfig,
         'cache',
         'api',
         'cache_control',
       ),
       staticFilesCacheControl = normalizeHeaderValue(
         staticFilesCacheControl,
         defaultStaticFilesCacheControl,
         apiConfig,
         'cache',
         'static_files',
         'cache_control',
       ),
       longLivedStaticFilesCacheControl = normalizeHeaderValue(
         longLivedStaticFilesCacheControl,
         defaultLongLivedStaticFilesCacheControl,
         apiConfig,
         'cache',
         'long_lived_static_files',
         'cache_control',
       ),
       longLivedStaticFilesCached = resolveLongLivedStaticFiles(
         longLivedStaticFilesCached,
         def: defaultLongLivedStaticFilesCached,
         apiConfig: apiConfig,
       ),
       crossOrigin =
           crossOrigin ?? APICrossOriginConfig.resolve(apiConfig: apiConfig),
       cacheStaticFilesResponses = resolveCacheStaticFilesResponses(
         cacheStaticFilesResponses,
         apiConfig: apiConfig,
       ),
       staticFilesCacheMaxMemorySize = resolveStaticFilesCacheMaxMemorySize(
         staticFilesCacheMaxMemorySize,
         apiConfig: apiConfig,
       ),
       staticFilesCacheMaxContentLength =
           resolveStaticFilesCacheMaxContentLength(
             staticFilesCacheMaxContentLength,
             apiConfig: apiConfig,
           ),
       cookieless = resolveCookieless(cookieless, apiConfig: apiConfig),
       useSessionID = resolveUseSessionID(
         cookieless,
         useSessionID,
         apiConfig: apiConfig,
       ),
       totalWorkers = resolveTotalWorkers(totalWorkers, apiConfig: apiConfig),
       maxPayloadLength = resolveMaxPayloadLength(
         maxPayloadLength,
         apiConfig: apiConfig,
       ),
       decompressPayload = resolveDecompressPayload(
         decompressPayload,
         apiConfig: apiConfig,
       ),
       compressionEncodings = resolveCompressionEncodings(
         compressionEncodings,
         apiConfig: apiConfig,
       ),
       brotliQuality = resolveBrotliQuality(
         brotliQuality,
         apiConfig: apiConfig,
       ),
       logToConsole = resolveLogToConsole(logToConsole, apiConfig: apiConfig),
       logQueue = resolveLogQueue(logQueue, apiConfig: apiConfig),
       args = resolveArgs(args);

  static ArgsSimple resolveArgs(Object? args) {
    if (args == null) return ArgsSimple();
    if (args is ArgsSimple) return args;

    if (args is List) {
      return ArgsSimple.parse(args.map((e) => e.toString()).toList());
    } else if (args is String) {
      return ArgsSimple.fromEncodedJson(args);
    }

    return ArgsSimple();
  }

  factory APIServerConfig.fromArgs(List<String> args) {
    var a = ArgsSimple.parse(args);

    var development = a.flagOr('development', null);

    var name = a.optionAsString('name');
    var version = a.optionAsString('version');

    var port = a.optionAsInt('port');
    var securePort = a.optionAsInt('secure-port');
    var address = a.optionAsString('address');

    var letsEncrypt = a.flag('letsencrypt');
    var letsEncryptProduction = letsEncrypt
        ? a.flagOr('letsencrypt-production', null)
        : false;
    var allowRequestLetsEncryptCertificate = letsEncrypt
        ? a.flagOr('allow-request-letsencrypt-certificate', null)
        : false;
    var letsEncryptDirectory = letsEncrypt
        ? a.optionAsDirectory('letsencrypt-directory')
        : null;

    var hotReload = a.flag('hot-reload');
    var totalWorkers = a.optionAsInt('total-workers');

    var cookieless = a.flagOr('cookieless', null);
    var useSessionID = a.flagOr(
      'use-session-id',
      cookieless != null ? !cookieless : null,
    );

    var apiCacheControl = a.optionAsString('api-cache-control');
    var staticFilesCacheControl = a.optionAsString(
      'static-files-cache-control',
    );

    var longLivedStaticFilesCacheControl = a.optionAsString(
      'long-lived-static-files-cache-control',
    );
    var longLivedStaticFilesCached = a.optionAsList(
      'long-lived-static-files-cached',
    );

    var cacheStaticFilesResponses = a.optionAsBool(
      'cache-static-files-responses',
    );
    var staticFilesCacheMaxMemorySize = a.optionAsInt(
      'static-files-cache-max-memory-size',
    );
    var staticFilesCacheMaxContentLength = a.optionAsInt(
      'static-files-cache-max-content-length',
    );

    var maxPayloadLength = a.optionAsInt('max-payload-length');
    var decompressPayload = a.flagOr('decompress-payload', null);

    var compressionEncodings = a.optionAsString('compression-encodings');
    var brotliQuality = a.optionAsInt('brotli-quality');

    var logToConsole = a.flagOr('log-toConsole', null);

    var logQueue = a.flagOr('log-queue', null);

    var documentRoot = a.optionAsDirectory('document-root');

    var domains = a.optionAsList('domains');

    var apiConfigUri = a.optionAsString("api-config");
    if (apiConfigUri == null) {
      var arg0 = a.argumentAsString(0);
      if (arg0 != null &&
          (arg0.endsWith('.yml') ||
              arg0.endsWith('.yaml') ||
              arg0.endsWith('.json'))) {
        apiConfigUri = arg0;
      }
    }

    var apiConfig = apiConfigUri != null ? APIConfig.from(apiConfigUri) : null;

    var serverResponseDelay = tryParseDuration(
      a.optionAsString('server-response-delay') ??
          apiConfig?.getPath<String>('server', 'response-delay'),
    );

    var crossOrigin = APICrossOriginConfig.resolve(
      apiConfig: apiConfig,
      args: a,
    );

    return APIServerConfig(
      development: development ?? apiConfig?.development,
      name: name,
      version: version,
      address: address,
      port: port,
      securePort: securePort,
      documentRoot: documentRoot,
      domains: domains,
      letsEncryptDirectory: letsEncryptDirectory,
      letsEncrypt: letsEncrypt,
      letsEncryptProduction: letsEncryptProduction,
      allowRequestLetsEncryptCertificate: allowRequestLetsEncryptCertificate,
      hotReload: hotReload,
      totalWorkers: totalWorkers,
      cookieless: cookieless,
      useSessionID: useSessionID,
      apiCacheControl: apiCacheControl,
      staticFilesCacheControl: staticFilesCacheControl,
      longLivedStaticFilesCacheControl: longLivedStaticFilesCacheControl,
      longLivedStaticFilesCached: longLivedStaticFilesCached,
      crossOrigin: crossOrigin,
      cacheStaticFilesResponses: cacheStaticFilesResponses,
      staticFilesCacheMaxMemorySize: staticFilesCacheMaxMemorySize,
      staticFilesCacheMaxContentLength: staticFilesCacheMaxContentLength,
      maxPayloadLength: maxPayloadLength,
      decompressPayload: decompressPayload,
      compressionEncodings: compressionEncodings,
      brotliQuality: brotliQuality,
      serverResponseDelay: serverResponseDelay,
      apiConfig: apiConfig,
      logToConsole: logToConsole,
      logQueue: logQueue,
      args: a,
    );
  }

  static String normalizeAddress(String? address, {APIConfig? apiConfig}) {
    address ??= apiConfig?.getPath('server', 'address');

    address = address?.trim() ?? '';

    if (address == '*' ||
        address == '0' ||
        address == '::' ||
        address == '0:0:0:0:0:0:0:0') {
      return '0.0.0.0';
    }

    if (address.isEmpty ||
        address == 'local' ||
        address == '1' ||
        address == '127' ||
        address == '::1' ||
        address == '0:0:0:0:0:0:0:1') {
      return 'localhost';
    }

    return address;
  }

  static int resolvePort(int? port, {APIConfig? apiConfig}) {
    port ??= apiConfig?.getPath('server', 'port');

    return port != null && port > 10 ? port : 80;
  }

  static int resolveSecurePort(
    int? securePort, {
    APIConfig? apiConfig,
    bool? letsEncrypt,
  }) {
    securePort ??= apiConfig?.getPath('server', 'securePort');

    return (letsEncrypt ?? false)
        ? (securePort != null && securePort > 10 ? securePort : 443)
        : (securePort ?? -1);
  }

  static String normalizeHeaderValue(
    String? header,
    String def, [
    APIConfig? apiConfig,
    String? k0,
    String? k1,
    String? k2,
    String? k3,
  ]) {
    header = header?.trim();
    if (header != null && header.isNotEmpty) {
      return header;
    } else {
      if (apiConfig != null && k0 != null) {
        var val = apiConfig.getPath(k0, k1, k2, k3);
        if (val != null) return val;
      }
      return def;
    }
  }

  static Map<String, Directory> resolveDomainsRoots(
    List domains, [
    Directory? rootDir,
  ]) {
    var domainsRoots = domains
        .map((e) {
          var s = e.toString();
          var parts = s.split('=');

          var domain = parts[0];

          if (parts.length == 1) {
            return rootDir != null ? MapEntry(domain, rootDir) : null;
          } else {
            var path = parts[1].trim();
            var dir = path.isNotEmpty ? Directory(path) : rootDir;
            return dir != null ? MapEntry(domain, dir) : null;
          }
        })
        .nonNulls
        .toMapFromEntries();
    return domainsRoots;
  }

  static bool resolveLetsEncryptProduction(
    bool? letsEncryptProduction, {
    APIConfig? apiConfig,
  }) {
    letsEncryptProduction ??= apiConfig?.getPath('letsencrypt', 'production');
    letsEncryptProduction ??= false;
    return letsEncryptProduction;
  }

  static bool resolveAllowRequestLetsEncryptCertificate(
    bool? allowRequestLetsEncryptCertificate, {
    APIConfig? apiConfig,
  }) {
    allowRequestLetsEncryptCertificate ??= apiConfig?.getPath(
      'letsencrypt',
      'allow-request-certificate',
    );
    allowRequestLetsEncryptCertificate ??= false;
    return allowRequestLetsEncryptCertificate;
  }

  static Directory? resolveLetsEncryptDirectory(
    Object? directory, {
    APIConfig? apiConfig,
    bool letsEncrypt = false,
  }) {
    directory ??= apiConfig?.getPath('letsencrypt', 'directory');

    if (directory != null) {
      Directory? dir;
      if (directory is Directory) {
        dir = directory;
      } else if (directory is String) {
        directory = directory.trim();
        if (directory.isNotEmpty) {
          dir = Directory(directory);
        }
      }

      if (dir != null) {
        if (letsEncrypt && !dir.existsSync()) {
          dir.createSync(recursive: true);
        }
        return dir.existsSync() ? dir.absolute : dir;
      }
    }

    var paths = ['/etc/letsencrypt/live', '/etc/letsencrypt'];

    var userDir = _getUserDirectory();
    if (userDir != null) {
      paths.add(pack_path.join(userDir.path, '.letsencrypt'));
      paths.add(pack_path.join(userDir.path, '.lets-encrypt'));
      paths.add(pack_path.join(userDir.path, 'letsencrypt'));
      paths.add(pack_path.join(userDir.path, 'lets-encrypt'));
    }

    for (var p in paths) {
      var dir = Directory(p);
      if (dir.existsSync() && dir.statSync().canWrite) {
        return dir.absolute;
      }
    }

    if (letsEncrypt && userDir != null) {
      var dir = Directory(pack_path.join(userDir.path, '.letsencrypt'));
      dir.createSync();
      return dir;
    }

    return null;
  }

  static Directory? _getUserDirectory() =>
      resolveUserDirectory(Platform.environment, isWindows: Platform.isWindows);

  /// Resolves the user's home directory from the environment variables
  /// [envVars]: `USERPROFILE` on Windows, else `HOME` (each with the other as
  /// fallback). Returns `null` if not defined or not an existing directory.
  ///
  /// The shell's `~` is not used as a fallback: `Directory('~/')` is a
  /// literal directory named `~` (relative to the current directory), not
  /// the home directory.
  @visibleForTesting
  static Directory? resolveUserDirectory(
    Map<String, String> envVars, {
    required bool isWindows,
  }) {
    // `Platform.environment` keys are case-insensitive on Windows, but a
    // plain `Map` (tests) is not: try both spellings of `USERPROFILE`.
    var userProfile = envVars['USERPROFILE'] ?? envVars['UserProfile'];
    var home = envVars['HOME'];

    var candidates = isWindows ? [userProfile, home] : [home, userProfile];

    for (var path in candidates) {
      if (path == null || path.trim().isEmpty) continue;

      var dir = Directory(path);
      if (dir.existsSync()) {
        return dir.absolute;
      }
    }

    return null;
  }

  static int resolveTotalWorkers(int? totalWorkers, {APIConfig? apiConfig}) {
    totalWorkers ??= apiConfig?.getPath('server', 'totalWorkers');

    return (totalWorkers ?? 1).clamp(1, 100);
  }

  static bool resolveCookieless(bool? cookieless, {APIConfig? apiConfig}) {
    cookieless ??= apiConfig?.getPath('server', 'cookieless');
    return cookieless ?? false;
  }

  static bool resolveUseSessionID(
    bool? cookieless,
    bool? useSessionID, {
    APIConfig? apiConfig,
  }) {
    cookieless = resolveCookieless(cookieless, apiConfig: apiConfig);
    if (cookieless) return false;

    useSessionID ??= apiConfig?.getPath('server', 'use_session_id');
    return useSessionID ?? true;
  }

  static int? resolveMaxPayloadLength(
    int? maxPayloadLength, {
    APIConfig? apiConfig,
  }) {
    maxPayloadLength ??= apiConfig?.getPath('server', 'max_payload_length');
    return maxPayloadLength;
  }

  static bool resolveDecompressPayload(
    bool? decompressPayload, {
    APIConfig? apiConfig,
  }) {
    decompressPayload ??= apiConfig?.getPath('server', 'decompress_payload');
    return decompressPayload ?? false;
  }

  /// Resolves [compressionEncodings] (a [List] or a comma separated [String],
  /// e.g. `br,gzip`), falling back to `server.compression_encodings` in
  /// [apiConfig], then to [APIContentEncoding.defaultEncodings].
  ///
  /// - `true` (or `on`/`yes`) uses the defaults.
  /// - An empty value, `false` (or `none`/`off`/`no`) disables the response
  ///   compression.
  /// - Unknown encodings are ignored (logged). If none is known, the
  ///   defaults are used.
  static List<APIContentEncoding> resolveCompressionEncodings(
    Object? compressionEncodings, {
    APIConfig? apiConfig,
  }) {
    compressionEncodings ??= apiConfig?.getPath(
      'server',
      'compression_encodings',
    );

    if (compressionEncodings is bool) {
      return compressionEncodings
          ? APIContentEncoding.defaultEncodings
          : const <APIContentEncoding>[];
    }

    // Not defined, or enabled without a list:
    if (compressionEncodings == null ||
        _compressionEnabledValues.contains(
          compressionEncodings.toString().trim().toLowerCase(),
        )) {
      return APIContentEncoding.defaultEncodings;
    }

    var items = compressionEncodings is Iterable
        ? compressionEncodings
        : compressionEncodings.toString().split(',');

    var encodings = <APIContentEncoding>[];
    var unknown = <String>[];
    var disabled = false;

    for (var e in items) {
      var encoding = APIContentEncoding.parse(e);
      if (encoding != null) {
        if (!encodings.contains(encoding)) encodings.add(encoding);
        continue;
      }

      var name = '${e ?? ''}'.trim().toLowerCase();
      if (name.isEmpty) continue;

      if (_compressionDisabledValues.contains(name)) {
        disabled = true;
      } else {
        unknown.add(name);
      }
    }

    if (encodings.isEmpty && (disabled || unknown.isEmpty)) {
      return const <APIContentEncoding>[];
    }

    if (encodings.isEmpty) {
      _log.warning(
        "Unknown `compression_encodings`: $unknown. "
        "Using the defaults: ${APIContentEncoding.defaultEncodings.map((e) => e.name).toList()}",
      );
      return APIContentEncoding.defaultEncodings;
    } else if (unknown.isNotEmpty) {
      _log.warning("Ignoring unknown `compression_encodings`: $unknown");
    }

    return List.unmodifiable(encodings);
  }

  static const _compressionEnabledValues = {'true', 'on', 'yes'};

  static const _compressionDisabledValues = {'none', 'false', 'off', 'no'};

  /// Resolves [brotliQuality], falling back to `server.brotli_quality` in
  /// [apiConfig], then to [APIBrotli.defaultQuality]. Clamped to `0..11`.
  static int resolveBrotliQuality(int? brotliQuality, {APIConfig? apiConfig}) {
    if (brotliQuality == null) {
      var value = apiConfig?.getPath('server', 'brotli_quality');
      brotliQuality = value is num
          ? value.toInt()
          : int.tryParse('${value ?? ''}'.trim());
    }
    return (brotliQuality ?? APIBrotli.defaultQuality).clamp(0, 11);
  }

  static List<Pattern> resolveLongLivedStaticFiles(
    Object? patterns, {
    List<Pattern>? def,
    APIConfig? apiConfig,
  }) {
    List list;

    if (patterns is Iterable) {
      list = patterns.toList();
    } else if (patterns != null) {
      list = [patterns];
    } else {
      if (apiConfig != null) {
        list =
            apiConfig
                .getAsMap('cache')
                ?.getAsMap('long_lived_static_files')
                ?.getAsList('cached') ??
            [];
      } else {
        list = [];
      }
    }

    List<Pattern> files = list
        .map((e) {
          if (e is RegExp) return e;

          var s = e.toString().trim();
          if (s.isEmpty) return null;

          if (s.startsWith('re:')) {
            return RegExp(s.substring(3));
          } else if (s.startsWith('regexp:')) {
            return RegExp(s.substring(7));
          } else {
            return s;
          }
        })
        .nonNulls
        .toList();

    if (list.isEmpty) {
      return def ?? [];
    }

    return files;
  }

  static bool resolveCacheStaticFilesResponses(
    bool? cache, {
    APIConfig? apiConfig,
  }) {
    if (cache != null) return cache;

    if (apiConfig != null) {
      cache ??= apiConfig.getAs('cache-static-files-responses');
      cache ??= apiConfig.getAs('cache_static_files_responses');

      var entryCacheStaticFiles = apiConfig.getPath('cache', 'static_files');
      if (entryCacheStaticFiles is bool) {
        cache = entryCacheStaticFiles;
      }

      cache ??= apiConfig.getPath('cache', 'static_files', 'enabled');
    }

    cache ??= true;
    return cache;
  }

  static int resolveStaticFilesCacheMaxMemorySize(
    int? max, {
    APIConfig? apiConfig,
  }) {
    if (max != null) return max;

    if (apiConfig != null) {
      max ??= apiConfig.getAs('static-files-cache-max-memory-size');
      max ??= apiConfig.getAs('static_files_cache_max_memory_size');
      max ??= apiConfig.getPath('cache', 'static_files', 'max_memory_size');
    }

    max ??= APIServerResponseCache.defaultMaxMemorySize;
    return max;
  }

  static int resolveStaticFilesCacheMaxContentLength(
    int? max, {
    APIConfig? apiConfig,
  }) {
    if (max != null) return max;

    if (apiConfig != null) {
      max ??= apiConfig.getAs('static-files-cache-max-content-length');
      max ??= apiConfig.getAs('static_files_cache_max_content_length');
      max ??= apiConfig.getPath('cache', 'static_files', 'max_content_length');
    }

    max ??= APIServerResponseCache.defaultMaxContentLength;
    return max;
  }

  // If `logToConsole` not defined and NOT logging all, set `logToConsole = true`:
  static bool resolveLogToConsole(bool? logToConsole, {APIConfig? apiConfig}) {
    logToConsole ??= apiConfig?.getPath('log', 'console');

    return logToConsole ?? LoggerHandler.getLogAllTo() == null;
  }

  static bool resolveLogQueue(bool? logQueue, {APIConfig? apiConfig}) {
    logQueue ??= apiConfig?.getPath('log', 'queue');

    return logQueue ?? true;
  }

  /// Parses a set of domains to serve static files.
  ///
  /// - See: [APIServer.domainsRoots], [parseDomainPattern], [parseDomainDirectory].
  static Map<Pattern, Directory> parseDomains(
    Object? o, {
    APIConfig? apiConfig,
    Object? documentRoot,
    bool checkDirectoryExistence = false,
  }) {
    o ??= apiConfig?.get('domains');

    var documentRootDir = parseDomainDirectory(
      documentRoot,
      checkDirectoryExistence: checkDirectoryExistence,
    );

    var domains = _parseDomains(
      o,
      checkDirectoryExistence: checkDirectoryExistence,
    );

    var domains2 = {...domains, RegExp(r'.*'): ?documentRootDir};

    return domains2;
  }

  static Map<Pattern, Directory> _parseDomains(
    Object? o, {
    bool checkDirectoryExistence = false,
  }) {
    if (o == null) return {};

    if (o is Map) {
      var map = o.map(
        (key, value) => MapEntry(
          parseDomainPattern(key),
          parseDomainDirectory(
            value,
            checkDirectoryExistence: checkDirectoryExistence,
          ),
        ),
      );
      return _removeInvalidDomains(map);
    }

    List values;

    if (o is List) {
      values = o;
    } else if (o is String) {
      values = o.split('&');
    } else {
      values = [o];
    }

    var entries = values
        .map(
          (e) => parseDomainEntry(
            e,
            checkDirectoryExistence: checkDirectoryExistence,
          ),
        )
        .nonNulls
        .toList();
    if (entries.isEmpty) return {};

    var map = _removeInvalidDomains(
      Map<Pattern, Directory?>.fromEntries(entries),
    );

    return map.isNotEmpty ? map : {};
  }

  static Map<Pattern, Directory> _removeInvalidDomains(
    Map<Pattern, Directory?> domains,
  ) {
    return domains.entries
        .map((e) {
          var domain = e.key;
          var dir = e.value;
          if (dir == null || (domain is String && domain.isEmpty)) {
            return null;
          }
          return MapEntry(e.key, dir);
        })
        .nonNulls
        .toMapFromEntries();
  }

  /// Parses a domain entry as [MapEntry].
  ///
  /// - See [APIServer.domainsRoots].
  static MapEntry<Pattern, Directory?>? parseDomainEntry(
    Object? o, {
    bool checkDirectoryExistence = false,
  }) {
    if (o == null) return null;
    if (o is MapEntry) {
      return MapEntry(
        parseDomainPattern(o.key),
        parseDomainDirectory(
          o.value,
          checkDirectoryExistence: checkDirectoryExistence,
        ),
      );
    }

    var s = o.toString();

    var parts = s.split('=');
    var domain = parts[0].trim();
    var path = parts.length > 1 ? parts[1].trim() : '';

    return MapEntry(
      parseDomainPattern(domain),
      parseDomainDirectory(
        path,
        checkDirectoryExistence: checkDirectoryExistence,
      ),
    );
  }

  /// Parses a domain pattern.
  ///
  /// - If is in the format `r/.../` it will be parsed as a [RegExp]. Example: `r/(www\.)?mydomain.com/`
  /// - See [APIServer.domainsRoots].
  static Pattern parseDomainPattern(Pattern domainPatter) {
    if (domainPatter is RegExp) return domainPatter;

    var s = domainPatter.toString().trim();

    if (s.startsWith('r/') && s.endsWith('/')) {
      var re = s.substring(2, s.length - 1);
      return RegExp(re);
    }

    if (s == '*' || s == '.') {
      return RegExp(r'.*');
    }

    return s;
  }

  /// Parses a domain [Directory].
  ///
  /// - See [APIServer.domainsRoots].
  static Directory? parseDomainDirectory(
    Object? dirPath, {
    bool checkDirectoryExistence = false,
  }) {
    if (dirPath == null) return null;
    if (dirPath is Directory) return dirPath;
    var p = dirPath.toString();
    var dir = Directory(p);
    return !checkDirectoryExistence || dir.existsSync() ? dir : null;
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'version': version,
    'address': address,
    'port': port,
    'securePort': securePort,
    'domains': domainsRoots.map((k, v) => MapEntry(k, v.path)),
    'letsEncrypt': letsEncrypt,
    'letsEncryptProduction': letsEncryptProduction,
    if (letsEncryptDirectory != null)
      'letsEncryptDirectory': letsEncryptDirectory?.path,
    'cookieless': cookieless,
    'useSessionID': useSessionID,
    'hotReload': hotReload,
    'totalWorkers': totalWorkers,
    'apiCacheControl': apiCacheControl,
    'staticFilesCacheControl': staticFilesCacheControl,
    'longLivedStaticFilesCacheControl': longLivedStaticFilesCacheControl,
    'longLivedStaticFilesCached': longLivedStaticFilesCached.map((e) {
      if (e is RegExp) {
        return 'regexp:${e.pattern}';
      } else {
        return e.toString();
      }
    }).toList(),
    'crossOrigin': crossOrigin.toJson(),
    'cacheStaticFilesResponses': cacheStaticFilesResponses,
    'staticFilesCacheMaxMemorySize': staticFilesCacheMaxMemorySize,
    'staticFilesCacheMaxContentLength': staticFilesCacheMaxContentLength,
    'maxPayloadLength': maxPayloadLength,
    'decompressPayload': decompressPayload,
    'compressionEncodings': compressionEncodings.map((e) => e.name).toList(),
    'brotliQuality': brotliQuality,
    'logToConsole': logToConsole,
    'logQueue': logQueue,
    if (args.isNotEmpty) 'args': args.toList(),
  };

  factory APIServerConfig.fromJson(Map<String, dynamic> json) {
    return APIServerConfig(
      name: json['name'],
      version: json['version'],
      address: json['address'],
      port: json['port'],
      securePort: json['securePort'],
      domains: json['domains'],
      letsEncrypt: json['letsEncrypt'],
      letsEncryptProduction: json['letsEncryptProduction'],
      letsEncryptDirectory: json['letsEncryptDirectory'],
      cookieless: json['cookieless'],
      useSessionID: json['useSessionID'],
      hotReload: json['hotReload'],
      totalWorkers: json['totalWorkers'],
      apiCacheControl: json['apiCacheControl'],
      staticFilesCacheControl: json['staticFilesCacheControl'],
      longLivedStaticFilesCacheControl:
          json['longLivedStaticFilesCacheControl'],
      longLivedStaticFilesCached: json['longLivedStaticFilesCached'],
      crossOrigin: json['crossOrigin'] is Map
          ? APICrossOriginConfig.fromJson(json['crossOrigin'])
          : null,
      cacheStaticFilesResponses: json['cacheStaticFilesResponses'],
      maxPayloadLength: json['maxPayloadLength'],
      decompressPayload: json['decompressPayload'],
      compressionEncodings: json['compressionEncodings'],
      brotliQuality: json['brotliQuality'],
      logToConsole: json['logToConsole'],
      logQueue: json['logQueue'],
      args: json['args'],
    );
  }
}

/// Base class for an API Server.
abstract class _APIServerBase extends APIServerConfig {
  static final Map<Type, int> _idCounter = {};

  static int _newID(Object o) {
    var t = o.runtimeType;
    var c = _idCounter[t] ?? 0;
    ++c;
    _idCounter[t] = c;
    return c;
  }

  /// ID of this instance.
  late final int id = _newID(this);

  /// The API root of this server.
  final APIRoot apiRoot;

  /// If a `500` response's body has the error's stack trace: only in
  /// development (its [apiRoot]'s `APIConfig.development`, also in a
  /// worker's copy). Otherwise only the error's message: the stack trace is
  /// in the server's log (`SEVERE`), not sent to the client (it exposes the
  /// server's code and paths).
  ///
  /// Not by this server's [development]: no `APIServer` constructor sets it
  /// (`APIServerConfig.fromArgs`' `--development` doesn't reach it).
  bool get sendsStackTraces => apiRoot.apiConfig.development;

  _APIServerBase(
    this.apiRoot, {
    super.name,
    super.version,
    super.address,
    super.port,
    super.securePort,
    super.documentRoot,
    super.domains,
    super.letsEncrypt,
    super.letsEncryptProduction,
    super.letsEncryptDirectory,
    super.allowRequestLetsEncryptCertificate,
    super.hotReload,
    super.totalWorkers,
    super.cookieless,
    super.useSessionID,
    super.apiCacheControl,
    super.staticFilesCacheControl,
    super.longLivedStaticFilesCacheControl,
    super.longLivedStaticFilesCached,
    super.crossOrigin,
    super.cacheStaticFilesResponses,
    super.staticFilesCacheMaxMemorySize,
    super.staticFilesCacheMaxContentLength,
    super.maxPayloadLength,
    super.decompressPayload,
    super.compressionEncodings,
    super.brotliQuality,
    super.serverResponseDelay,
    super.logToConsole,
    super.logQueue,
  }) : super(apiConfig: apiRoot.apiConfig);

  _APIServerBase.fromConfig(this.apiRoot, APIServerConfig apiServerConfig)
    : super(
        name: apiServerConfig.name,
        version: apiServerConfig.version,
        address: apiServerConfig.address,
        port: apiServerConfig.port,
        securePort: apiServerConfig.securePort,
        domains: apiServerConfig.domainsRoots,
        letsEncrypt: apiServerConfig.letsEncrypt,
        letsEncryptProduction: apiServerConfig.letsEncryptProduction,
        letsEncryptDirectory: apiServerConfig.letsEncryptDirectory,
        allowRequestLetsEncryptCertificate:
            apiServerConfig.allowRequestLetsEncryptCertificate,
        hotReload: apiServerConfig.hotReload,
        totalWorkers: apiServerConfig.totalWorkers,
        cookieless: apiServerConfig.cookieless,
        useSessionID: apiServerConfig.useSessionID,
        apiCacheControl: apiServerConfig.apiCacheControl,
        staticFilesCacheControl: apiServerConfig.staticFilesCacheControl,
        longLivedStaticFilesCacheControl:
            apiServerConfig.longLivedStaticFilesCacheControl,
        longLivedStaticFilesCached: apiServerConfig.longLivedStaticFilesCached,
        crossOrigin: apiServerConfig.crossOrigin,
        cacheStaticFilesResponses: apiServerConfig.cacheStaticFilesResponses,
        staticFilesCacheMaxMemorySize:
            apiServerConfig.staticFilesCacheMaxMemorySize,
        staticFilesCacheMaxContentLength:
            apiServerConfig.staticFilesCacheMaxContentLength,
        maxPayloadLength: apiServerConfig.maxPayloadLength,
        decompressPayload: apiServerConfig.decompressPayload,
        compressionEncodings: apiServerConfig.compressionEncodings,
        brotliQuality: apiServerConfig.brotliQuality,
        serverResponseDelay: apiServerConfig.serverResponseDelay,
        logToConsole: apiServerConfig.logToConsole,
        logQueue: apiServerConfig.logQueue,
      );

  _APIServerBase.fromArgs(APIRoot apiRoot, List<String> args)
    : this.fromConfig(apiRoot, APIServerConfig.fromArgs(args));

  /// The `server` header value.
  String get serverName => '$name/$version';

  /// The host of [url];
  String get urlHost {
    switch (address) {
      case '0.0.0.0':
      case '127.0.0.1':
        return 'localhost';
      default:
        return address;
    }
  }

  /// The local URL of this server.
  String get url => 'http://$urlHost:$port/';

  /// The local `API-INFO` URL of this server.
  String get apiInfoURL => 'http://$urlHost:$port/${APIRoot.apiInfoRoute}';

  /// Returns `true` if the basic conditions for Let's Encrypt are configured.
  ///
  /// - See: [letsEncrypt], [letsEncryptDirectory], [domainsRoots].
  bool get canUseLetsEncrypt {
    return letsEncrypt && letsEncryptDirectory != null && domains.isNotEmpty;
  }

  bool _started = false;

  /// Returns `true` if this servers is started.
  bool get isStarted => _started;

  bool _starting = false;

  /// Returns `true` if this instance is currently in the process of starting.
  bool get isStarting => _starting;

  Future<bool>? _startAsync;

  /// Starts this server.
  Future<bool> start() async {
    if (_started) return true;
    _started = true;
    _starting = true;

    return _startAsync = _startImpl().then(
      (ok) {
        _starting = false;
        _startAsync = null;
        return ok;
      },
      onError: (e, s) {
        _starting = false;
        _startAsync = null;
        _log.severe("Initialization error", e, s);
        throw e;
      },
    );
  }

  Future<bool> _startImpl();

  Completer<bool>? _stopped;

  Completer<bool> get _stoppedCompleter => _stopped ??= Completer<bool>();

  /// Returns `true` if this server is closed.type
  ///
  /// A closed server can't processe new requests.
  bool get isStopped => _stopped?.isCompleted ?? false;

  /// Returns a [Future] that completes when this server stops.
  Future<bool> waitStopped() => _stoppedCompleter.future;

  bool _stopping = false;

  /// Stops/closes this server.
  Future<void> stop() async {
    if (!_started || _stopping || isStopped) return;
    _stopping = true;

    await _stopImpl();

    _stoppedCompleter.complete(true);
  }

  Future<void> _stopImpl();
}

/// An API HTTP Server
class APIServer extends _APIServerBase {
  APIServer(
    super.apiRoot,
    String address,
    int port, {
    super.name = 'Bones_API',
    super.version = BonesAPI.VERSION,
    super.securePort,
    super.letsEncrypt,
    super.letsEncryptProduction,
    super.allowRequestLetsEncryptCertificate,
    super.letsEncryptDirectory,
    super.hotReload,
    super.documentRoot,
    super.domains,
    super.cookieless,
    super.useSessionID,
    super.totalWorkers,
    super.apiCacheControl,
    super.staticFilesCacheControl,
    super.longLivedStaticFilesCacheControl,
    super.longLivedStaticFilesCached,
    super.crossOrigin,
    super.cacheStaticFilesResponses,
    super.maxPayloadLength,
    super.decompressPayload,
    super.compressionEncodings,
    super.brotliQuality,
    super.serverResponseDelay,
    super.logToConsole,
    super.logQueue,
  }) : super(address: address, port: port);

  APIServer.fromConfig(super.apiRoot, super.serverConfig) : super.fromConfig();

  APIServer.fromArgs(super.apiRoot, super.args) : super.fromArgs();

  final List<APIServerWorker> _auxiliaryWorkers = [];

  late final APIServerWorker _mainWorker;

  @override
  Future<bool> _startImpl() async {
    var mainWorker = _createWorker(0);

    var auxiliaryWorkers = <APIServerWorker>[];
    var totalAuxiliaryWorkers = totalWorkers - 1;

    if (totalAuxiliaryWorkers >= 1) {
      // The `apiRoot` is sent to (copied into) the auxiliary workers'
      // `Isolate`s:
      apiRoot.prepareForIsolateCopy();

      auxiliaryWorkers = List.generate(
        totalAuxiliaryWorkers,
        (i) => _createWorker(i + 1),
      );
    }

    _mainWorker = mainWorker;

    assert(_auxiliaryWorkers.isEmpty);
    _auxiliaryWorkers.addAll(auxiliaryWorkers);

    Map<APIServerWorker, (Isolate?, PortListener?, SendPort?, Future<bool>?)>?
    workersSpawns;

    if (totalAuxiliaryWorkers >= 1) {
      _log.info("Spawning $totalAuxiliaryWorkers parallel workers...");

      try {
        workersSpawns = await _auxiliaryWorkers
            .map((e) => MapEntry(e, e.spawnIsolate()))
            .toMapFromEntries()
            .resolveAllValues();
      } finally {
        // Copied: the `apiRoot` internals back in the instance.
        apiRoot.finishIsolateCopy();
      }

      _log.info("Spawned $totalAuxiliaryWorkers parallel workers.");
    }

    var mainOK = await mainWorker.start();

    if (!mainOK) {
      _log.severe("Can't start main `APIServerWorker`> $this");
      return false;
    }

    if (workersSpawns != null) {
      for (var e in workersSpawns.entries) {
        var worker = e.key;
        var workerSpawn = e.value;
        var spawnPortListener = workerSpawn.$2;
        var resumePort = workerSpawn.$3;

        var ok = false;
        if (spawnPortListener != null && resumePort != null) {
          var confirmedAsync = spawnPortListener.next();
          resumePort.send("resume");
          var confirmed = await confirmedAsync;
          ok = confirmed == 'confirm';
        }

        if (!ok) {
          _log.severe(
            "Can't start #${worker.workerIndex}/$totalWorkers `APIServerWorker`> $this",
          );

          return false;
        }
      }
    }

    await _log.flushMessages(delay: Duration(milliseconds: 50));

    return true;
  }

  APIServerWorker _createWorker(int workerIndex) {
    return APIServerWorker(
      workerIndex,
      apiRoot,
      address: address,
      domains: domainsRoots,
      apiCacheControl: apiCacheControl,
      staticFilesCacheControl: staticFilesCacheControl,
      longLivedStaticFilesCacheControl: longLivedStaticFilesCacheControl,
      longLivedStaticFilesCached: longLivedStaticFilesCached,
      crossOrigin: crossOrigin,
      cacheStaticFilesResponses: cacheStaticFilesResponses,
      staticFilesCacheMaxMemorySize: staticFilesCacheMaxMemorySize,
      staticFilesCacheMaxContentLength: staticFilesCacheMaxContentLength,
      maxPayloadLength: maxPayloadLength,
      decompressPayload: decompressPayload,
      compressionEncodings: compressionEncodings,
      brotliQuality: brotliQuality,
      letsEncryptDirectory: letsEncryptDirectory,
      securePort: securePort,
      useSessionID: useSessionID,
      logToConsole: this.logToConsole,
      logQueue: logQueue,
      port: port,
      letsEncrypt: letsEncrypt,
      letsEncryptProduction: letsEncryptProduction,
      allowRequestLetsEncryptCertificate: allowRequestLetsEncryptCertificate,
      name: name,
      version: version,
      hotReload: hotReload,
      cookieless: cookieless,
      totalWorkers: totalWorkers,
      serverResponseDelay: serverResponseDelay,
    );
  }

  @override
  Future<void> _stopImpl() async {
    for (var worker in _auxiliaryWorkers) {
      await worker.stop();
    }

    await _mainWorker.stop();
  }

  /// Converts a [request] to an [APIRequest].
  static FutureOr<APIRequest> toAPIRequest(
    Request request, {
    required bool cookieless,
    required bool useSessionID,
    int? maxPayloadLength,
    bool? decompressPayload,
  }) {
    var requestTime = DateTime.now();

    var method = parseAPIRequestMethod(request.method) ?? APIRequestMethod.GET;

    var headers = _flattenSingleValues(request.headersAll);

    if (cookieless) {
      headers.remove('cookie');
    }

    var requestedUri = request.requestedUri;

    var path = requestedUri.path;
    var parameters = _flattenSingleValues(requestedUri.queryParametersAll);

    var scheme = requestedUri.scheme;

    var connectionInfo = _getConnectionInfo(request);
    var requesterAddress = connectionInfo?.remoteAddress.address;

    var requesterSource = requesterAddress == null
        ? APIRequesterSource.unknown
        : (_isLocalAddress(requesterAddress)
              ? APIRequesterSource.local
              : APIRequesterSource.remote);

    String? sessionID;
    bool newSession = false;

    if (useSessionID && !cookieless) {
      var cookies = _parseCookies(request);
      if (cookies != null && cookies.isNotEmpty) {
        sessionID = cookies[sessionIDCookieName] ?? cookies['SESSION_ID'];
      }

      if (sessionID == null) {
        sessionID = APISession.generateSessionID();
        newSession = true;
      }
    }

    var keepAlive = false;

    if (request.protocolVersion == '1.1') {
      var headerConnection = headers[HttpHeaders.connectionHeader];
      if (headerConnection != null) {
        keepAlive = equalsIgnoreAsciiCase('$headerConnection', 'Keep-Alive');
      }
    }

    var credential = _resolveCredential(request);

    var parsingDuration = DateTime.now().difference(requestTime);

    return _resolvePayload(
      request,
      maxPayloadLength: maxPayloadLength,
      decompressPayload: decompressPayload,
    ).resolveMapped((payloadResolved) {
      var mimeType = payloadResolved?.mimeType;
      var payload = payloadResolved?.payload;
      var payloadBytes = payloadResolved?.bytes;

      Map<String, dynamic> parametersResolved;

      if (mimeType != null && payload != null && mimeType.isFormURLEncoded) {
        var payloadMap = payload as Map<String, dynamic>;

        parametersResolved = parameters.isEmpty
            ? payloadMap
            : <String, dynamic>{...parameters, ...payloadMap};

        payload = null;
        mimeType = null;
      } else {
        // `parameters` was just built by this method and is not shared, so
        // there is nothing to defend against by copying it again.
        parametersResolved = parameters;
      }

      var req = APIRequest(
        method,
        path,
        protocol: 'HTTP/${request.protocolVersion}',
        keepAlive: keepAlive,
        parameters: parametersResolved,
        requesterSource: requesterSource,
        requesterAddress: requesterAddress,
        headers: headers,
        sessionID: sessionID,
        newSession: newSession,
        credential: credential,
        scheme: scheme,
        requestedUri: requestedUri,
        originalRequest: request,
        payload: payload,
        payloadMimeType: mimeType,
        payloadBytes: payloadBytes,
        time: requestTime,
        parsingDuration: parsingDuration,
      );

      return req;
    });
  }

  /// Flattens a multi-value map (request headers or query parameters):
  /// a key with exactly one value maps to that `String`, any other key keeps
  /// its `List<String>`. Used by [toAPIRequest], so that the common
  /// single-value case is read as a plain `String` by [APIRequest] users.
  static Map<String, Object> _flattenSingleValues(
    Map<String, List<String>> multiValues,
  ) => Map.fromEntries(
    multiValues.entries.map((e) {
      var values = e.value;
      return MapEntry(e.key, values.length == 1 ? values[0] : values);
    }),
  );

  static Map<String, String>? _parseCookies(Request request) {
    var headerCookies = request.headersAll['cookie'];
    if (headerCookies == null || headerCookies.isEmpty) return null;

    var cookies = <String, String>{};

    for (var line in headerCookies) {
      for (var c in line.split(';')) {
        var idx = c.indexOf('=');
        if (idx > 0) {
          var k = c.substring(0, idx).trim();
          var v = c.substring(idx + 1).trim();
          cookies[k] = v;
        }
      }
    }

    return cookies;
  }

  static final MimeType _mimeTypeTextPlain = MimeType.parse(
    MimeType.textPlain,
  )!;

  /// The bytes of an empty body (`Content-Length: 0`), shared by every such
  /// request in [_resolvePayload] instead of a new `Uint8List(0)` each time.
  /// Safe to share: a 0-length list has no element to change, and its length
  /// is fixed.
  static final Uint8List _emptyPayloadBytes = Uint8List(0);

  /// How much of a request body [_logPreview] shows.
  static const _logPreviewLength = 256;

  /// A JSON member (`"name": value`): a string (with escapes) or a scalar.
  static final RegExp _jsonMemberRegExp = RegExp(
    r'"((?:[^"\\]|\\.){1,128})"(\s*:\s*)("(?:[^"\\]|\\.)*"|[^,}\]\s]+)',
  );

  /// [s] (a JSON text that failed to decode: can't be parsed to mask it)
  /// with the values of its sensitive members ([APIRequest.isSensitiveName],
  /// e.g. `"password": "..."`) masked as `"<sensitive>"`. Only its start
  /// (4 x [_logPreviewLength]), as [_logPreview] shows less. A member broken
  /// by the decoding error (e.g. an unterminated string) isn't matched.
  static String _maskSensitiveJsonMembers(String s) {
    var limit = _logPreviewLength * 4;
    if (s.length > limit) s = s.substring(0, limit);

    return s.replaceAllMapped(_jsonMemberRegExp, (m) {
      var name = m[1]!;
      if (!APIRequest.isSensitiveName(name)) return m[0]!;
      return '"$name"${m[2]}"<sensitive>"';
    });
  }

  /// The start of a client's request body [s], for a log line: at most
  /// [_logPreviewLength] characters, with `…` when cut (never in the middle
  /// of a surrogate pair). Used by [_resolvePayloadFromString] to log a body
  /// that fails to decode without writing all of it (it may be large, or
  /// hold secrets). Its sensitive JSON members are masked
  /// ([_maskSensitiveJsonMembers]).
  static String _logPreview(String s) {
    s = _maskSensitiveJsonMembers(s);
    if (s.length <= _logPreviewLength) return s;
    var end = _logPreviewLength;
    // A high surrogate at the cut: keep its pair out of the preview too.
    var last = s.codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end--;
    return '${s.substring(0, end)}…';
  }

  /// Whether [request] says it has a body without a `Content-Length` (a
  /// chunked `Transfer-Encoding`): [_resolvePayload] reads it then too.
  static bool _hasChunkedBody(Request request) {
    var transferEncoding = request.headers[HttpHeaders.transferEncodingHeader];
    return transferEncoding != null &&
        transferEncoding.toLowerCase().contains('chunked');
  }

  /// Whether [request]'s body is compressed (a `Content-Encoding` other than
  /// `identity`): with payload decompression off, [_resolvePayload] passes it
  /// as bytes instead of decoding the compressed bytes as text.
  static bool _isCompressedBody(Request request) {
    var contentEncoding = request.headers[HttpHeaders.contentEncodingHeader]
        ?.trim()
        .toLowerCase();
    return contentEncoding != null &&
        contentEncoding.isNotEmpty &&
        contentEncoding != 'identity';
  }

  static final MimeType _mimeTypeOctetStream = MimeType.parse(
    'application/octet-stream',
  )!;

  static FutureOr<_ResolvedPayload?> _resolvePayload(
    Request request, {
    int? maxPayloadLength,
    bool? decompressPayload,
  }) {
    var contentLength = request.contentLength;

    if (maxPayloadLength != null &&
        maxPayloadLength >= 0 &&
        contentLength != null &&
        contentLength > maxPayloadLength) {
      throw StateError(
        "Can't read payload. `Content-Length` ($contentLength) exceeds `maxPayloadLength` ($maxPayloadLength).",
      );
    }

    var contentMimeType = _resolveContentMimeType(request);
    // No body: neither a length nor a type, and not chunked (a chunked body
    // has no `Content-Length`, and may have no `Content-Type` either).
    if (contentLength == null &&
        contentMimeType == null &&
        !_hasChunkedBody(request)) {
      return Future.value(null);
    }

    var mimeType = contentMimeType ?? _mimeTypeTextPlain;

    // A compressed body that isn't decompressed: its bytes as they came (as
    // `application/octet-stream`), not decoded as text (garbage, and a JSON
    // decoding error).
    if (decompressPayload != true &&
        contentLength != 0 &&
        _isCompressedBody(request)) {
      return _resolvePayloadBytes(
        _mimeTypeOctetStream,
        request,
        maxPayloadLength: maxPayloadLength,
        decompressPayload: decompressPayload,
      );
    }

    if (mimeType.isStringType) {
      if (contentLength == 0) {
        return (mimeType: mimeType, payload: '', bytes: _emptyPayloadBytes);
      }

      var resolved = _resolvePayloadFromString(
        mimeType,
        request,
        maxPayloadLength: maxPayloadLength,
        decompressPayload: decompressPayload,
      );

      // Only chunked (neither a length nor a type): an empty one is no body,
      // as a request without one (`null`, not an empty `text/plain`).
      if (contentLength == null && contentMimeType == null) {
        return resolved.then((r) => r.bytes.isEmpty ? null : r);
      }

      return resolved;
    } else {
      if (contentLength == 0) {
        return (
          mimeType: mimeType,
          payload: _emptyPayloadBytes,
          bytes: _emptyPayloadBytes,
        );
      }

      return _resolvePayloadBytes(
        mimeType,
        request,
        maxPayloadLength: maxPayloadLength,
        decompressPayload: decompressPayload,
      );
    }
  }

  static MimeType? _resolveContentMimeType(Request request) {
    var contentType = request.headers[HttpHeaders.contentTypeHeader];

    var mimeType = MimeType.parse(contentType);

    if (mimeType == null) {
      var requestedUri = request.requestedUri;
      mimeType = _resolveMimeTypeByExtension(requestedUri.path);

      mimeType ??= requestedUri.queryParameters.entries
          .map((e) => _resolveMimeTypeByExtension(e.value))
          .nonNulls
          .firstOrNull;
    }

    return mimeType;
  }

  static MimeType? _resolveMimeTypeByExtension(String? path) {
    if (path == null || path.isEmpty) return null;

    var idx = path.lastIndexOf('.');
    if (idx < 0) return null;

    var ext = path.substring(idx + 1);
    return MimeType.byExtension(ext, defaultAsApplication: false);
  }

  static Future<_ResolvedPayload> _resolvePayloadFromString(
    MimeType mimeType,
    Request request, {
    int? maxPayloadLength,
    bool? decompressPayload,
  }) =>
      _loadPayloadString(
        mimeType,
        request,
        maxPayloadLength: maxPayloadLength,
        decompressPayload: decompressPayload,
      ).then((loaded) {
        var (s, bytes) = loaded;

        // An empty or undecodable JSON body has no payload (as before), but
        // its bytes are still passed on, for `APIRequest.payloadBytes`.
        _ResolvedPayload noPayload() =>
            (mimeType: null, payload: null, bytes: bytes);

        Object payload = s;
        if (mimeType.isJSON) {
          var bodyLength = s.length;
          s = s.trim();
          if (s.isEmpty) return noPayload();
          try {
            payload = json.decode(s);
          } catch (e, stackTrace) {
            // Not `s`: it would shadow the payload `s` logged below. Only a
            // prefix of it: the body comes from the client, so it can be
            // large or hold credentials and personal data. The length is the
            // body's, before trimming.
            _log.severe(
              "_resolvePayloadFromString> Error decoding JSON "
              "($bodyLength chars): <<${_logPreview(s)}>>",
              e,
              stackTrace,
            );
            return noPayload();
          }
        } else if (mimeType.isFormURLEncoded) {
          payload = decodeQueryStringParameters(s, charset: mimeType.charset);
        }

        return (mimeType: mimeType, payload: payload, bytes: bytes);
      });

  /// Reads the [request] body and decodes it with the [mimeType] charset
  /// (`UTF-8` by default, falling back to `latin1` on invalid bytes).
  /// Returns the decoded text and the bytes it was decoded from, which
  /// [_resolvePayloadFromString] keeps for [APIRequest.payloadBytes].
  static Future<(String, Uint8List)> _loadPayloadString(
    MimeType mimeType,
    Request request, {
    int? maxPayloadLength,
    bool? decompressPayload,
  }) =>
      _readPayloadBytes(
        request,
        maxPayloadLength: maxPayloadLength,
        decompressPayload: decompressPayload,
      ).then((allBytes) {
        var encoding = mimeType.charsetEncoding ?? utf8;

        String s;
        try {
          s = encoding.decode(allBytes);
        } catch (_) {
          s = latin1.decode(allBytes);
        }

        return (s, allBytes);
      });

  /// Reads the [request] body as bytes, for a non-text [mimeType] (or a
  /// compressed body not decompressed): used by [_resolvePayload]. The
  /// payload and the received bytes are the same buffer (no copy of a large
  /// upload); [APIRequest.payloadBytes] is a read-only view of it, but
  /// changing the payload in place shows there too.
  static Future<_ResolvedPayload> _resolvePayloadBytes(
    MimeType mimeType,
    Request request, {
    int? maxPayloadLength,
    bool? decompressPayload,
  }) =>
      _readPayloadBytes(
        request,
        maxPayloadLength: maxPayloadLength,
        decompressPayload: decompressPayload,
      ).then(
        (allBytes) => (mimeType: mimeType, payload: allBytes, bytes: allBytes),
      );

  /// Reads the whole [request] body and passes its blocks to
  /// [_loadPayloadBytes] (size check and optional decompression).
  /// Shared by [_loadPayloadString] and [_resolvePayloadBytes], which only
  /// differ in how they interpret the resulting bytes.
  static Future<Uint8List> _readPayloadBytes(
    Request request, {
    int? maxPayloadLength,
    bool? decompressPayload,
  }) => request.read().toList().then(
    (bs) => _loadPayloadBytes(
      request,
      bs,
      maxPayloadLength: maxPayloadLength,
      decompressPayload: decompressPayload,
    ),
  );

  /// Returns [bytes] itself when it is already a [Uint8List] (no copy),
  /// otherwise a [Uint8List] copy of it. Used for the single-block payload
  /// in [_loadPayloadBytes] and for the `gzip`/`deflate` decoder outputs.
  static Uint8List _toUint8List(List<int> bytes) =>
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes);

  /// The decoded size limit of a Brotli request payload when
  /// `maxPayloadLength` is not defined (`64 MB`): a few bytes of Brotli
  /// can decode to GBs (a "decompression bomb"). See [decompressPayload].
  static int defaultMaxBrotliPayloadLength = 64 * 1024 * 1024;

  static FutureOr<Uint8List> _loadPayloadBytes(
    Request request,
    List<List<int>> payloadBlocks, {
    int? maxPayloadLength,
    bool? decompressPayload,
  }) {
    maxPayloadLength ??= -1;
    decompressPayload ??= false;

    var allBytesSz = payloadBlocks.length == 1
        ? payloadBlocks[0].length
        : payloadBlocks.map((e) => e.length).sum;

    // Checked before copying/concatenating, so an oversized payload is
    // rejected without allocating its buffer:
    if (maxPayloadLength >= 0 && allBytesSz > maxPayloadLength) {
      throw StateError(
        "Payload size ($allBytesSz) exceeds `maxPayloadLength` ($maxPayloadLength).",
      );
    }

    Uint8List bytes;

    if (payloadBlocks.length == 1) {
      // A single block needs no concatenation (and no copy if it's already
      // a `Uint8List`):
      bytes = _toUint8List(payloadBlocks[0]);
    } else {
      bytes = Uint8List(allBytesSz);
      var bytesOffset = 0;

      for (var i = 0; i < payloadBlocks.length; ++i) {
        var l = payloadBlocks[i];
        var lng = l.length;

        bytes.setRange(bytesOffset, bytesOffset + lng, l);
        bytesOffset += lng;
      }

      assert(bytesOffset == allBytesSz);
    }

    if (!decompressPayload || bytes.isEmpty) return bytes;

    // Case-insensitive (`GZIP`, `Identity`), as [_isCompressedBody]:
    var contentEncoding = request.headers[HttpHeaders.contentEncodingHeader]
        ?.trim()
        .toLowerCase();

    FutureOr<Uint8List> decoded;

    switch (contentEncoding) {
      case null:
      case '':
      case 'identity':
        return bytes;
      case 'gzip':
        decoded = _decodePayloadGzip(bytes, maxPayloadLength);
      case 'deflate':
        decoded = _decodePayloadZlib(bytes);
      case 'br':
        decoded = _decodePayloadBrotli(bytes, maxPayloadLength);
      default:
        throw UnsupportedError("Unknown `Content-Encoding`: $contentEncoding");
    }

    final maxLength = maxPayloadLength;

    return decoded.resolveMapped((bytes) {
      if (maxLength >= 0 && bytes.length > maxLength) {
        throw StateError(
          "Decompressed `$contentEncoding` payload size (${bytes.length}) exceeds `maxPayloadLength` ($maxLength).",
        );
      }
      return bytes;
    });
  }

  static Uint8List _decodePayloadGzip(Uint8List bytes, int maxPayloadLength) {
    if (maxPayloadLength >= 0) {
      final byteData = ByteData.sublistView(bytes);
      var gzipUncompressedSize = byteData.getUint32(
        bytes.length - 4,
        Endian.little,
      );

      if (gzipUncompressedSize < 0 || gzipUncompressedSize > maxPayloadLength) {
        throw StateError(
          "Can't decompress payload of size ${bytes.length}: GZip payload uncompressed size ($gzipUncompressedSize) exceeds `maxPayloadLength` ($maxPayloadLength).",
        );
      }
    }

    return _toUint8List(gzip.decode(bytes));
  }

  /// Decodes in the [compressionIsolatePool] (not blocking the event loop),
  /// up to `maxPayloadLength`, or [defaultMaxBrotliPayloadLength] if not
  /// defined: checked while decoding (Brotli has no uncompressed size
  /// trailer).
  static Future<Uint8List> _decodePayloadBrotli(
    Uint8List bytes,
    int maxPayloadLength,
  ) {
    final limit = maxPayloadLength >= 0
        ? maxPayloadLength
        : defaultMaxBrotliPayloadLength;

    return APIBrotli.decodeAsync(bytes, maxOutputSize: limit).catchError(
      (Object e) => throw StateError(
        "Can't decompress payload of size ${bytes.length}: Brotli payload uncompressed size exceeds ${maxPayloadLength >= 0 ? '`maxPayloadLength`' : '`defaultMaxBrotliPayloadLength`'} ($limit).",
      ),
      test: (e) =>
          e is BrotliException && e.code == BrotliErrorCode.outputLimitExceeded,
    );
  }

  static Uint8List _decodePayloadZlib(Uint8List bytes) {
    return _toUint8List(zlib.decode(bytes));
  }

  static final RegExp _regExpSpace = RegExp(r'\s+');

  static APICredential? _resolveCredential(Request request) {
    var headerAuthorization = request.headers.getIgnoreCase('Authorization');
    if (headerAuthorization == null) return null;

    var idx = headerAuthorization.indexOf(_regExpSpace);
    if (idx <= 0) return null;

    var credentialType = headerAuthorization
        .substring(0, idx)
        .trim()
        .toLowerCase();
    var credential = headerAuthorization.substring(idx + 1).trim();

    if (credentialType == 'basic') {
      var decoded = base64.decode(credential);
      var decodedStr = utf8.decode(decoded);
      var idx2 = decodedStr.indexOf(':');

      var username = decodedStr.substring(0, idx2);
      var password = decodedStr.substring(idx2 + 1);

      return APICredential(username, passwordHash: password);
    } else if (credentialType == 'bearer') {
      return APICredential('', token: credential);
    } else if (credentialType == 'digest') {
      throw UnsupportedError('Unsupported `Authorization` type: digest');
    }

    return null;
  }

  static bool _isLocalAddress(String address) =>
      address == '127.0.0.1' ||
      address == '0.0.0.0' ||
      address == '::1' ||
      address == '::';

  static HttpConnectionInfo? _getConnectionInfo(Request request) {
    var val = request.context['shelf.io.connection_info'];
    return val is HttpConnectionInfo ? val : null;
  }

  static const String headerXAccessToken = "X-Access-Token";
  static const String headerXAccessTokenExpiration =
      "X-Access-Token-Expiration";

  /// The cookie that carries the session ID (see [APIRequest.sessionID]).
  static const String sessionIDCookieName = 'SESSIONID';

  /// The `Server-Timing` header (lower-case, as `shelf` normalizes it).
  static const String headerServerTiming = 'server-timing';

  /// The `Keep-Alive` header (lower-case, as `shelf` normalizes it).
  static const String headerKeepAlive = 'keep-alive';

  /// The `Content-Length` header (lower-case, as `shelf` normalizes it).
  static const String headerContentLength = 'content-length';

  /// The header identifying the [APIServerWorker] that answered a request:
  /// `workerIndex/totalWorkers`.
  static const String headerXAPIServerWorker = 'X-API-Server-Worker';

  /// The header flagging a `cookieless` server. See [headerXCookielessServerValue].
  static const String headerXCookielessServer = "X-Cookieless-Server";

  /// The [headerXCookielessServer] value.
  static const String headerXCookielessServerValue = "Blocking all cookies";

  static final String exposeHeaders = APICORSConfig.defaultExposeHeaders.join(
    ', ',
  );

  /// Sets the `CORS` headers of [response], as configured by [cors]
  /// (defaults to [APICORSConfig] defaults).
  static void setCORS(
    APIRequest request,
    APIResponse response, {
    APICORSConfig? cors,
  }) {
    cors ??= APICORSConfig();

    var origin = getOrigin(request);

    var allowOrigin = cors.resolveAllowOrigin(origin);
    if (allowOrigin != null) {
      response.headers[HttpHeaders.accessControlAllowOriginHeader] =
          allowOrigin;
    }

    if (cors.varyOrigin) {
      response.headers[HttpHeaders.varyHeader] = _resolveVaryWithOrigin(
        response.headers[HttpHeaders.varyHeader],
      );
    }

    var allowMethods = cors.allowMethods;
    if (allowMethods.isNotEmpty) {
      response.headers[HttpHeaders.accessControlAllowMethodsHeader] =
          allowMethods.join(',');
    }

    response.headers[HttpHeaders.accessControlAllowCredentialsHeader] =
        cors.allowCredentials ? "true" : "false";

    var allowHeaders = cors.resolveAllowHeaders(origin);
    if (allowHeaders.isNotEmpty) {
      response.headers[HttpHeaders.accessControlAllowHeadersHeader] =
          allowHeaders.join(', ');
    }

    var exposeHeaders = cors.exposeHeaders;
    if (exposeHeaders.isNotEmpty) {
      response.headers[HttpHeaders.accessControlExposeHeadersHeader] =
          exposeHeaders.join(', ');
    }

    // Only a preflight response can be cached by `Access-Control-Max-Age`:
    if (cors.maxAge > 0 && request.method == APIRequestMethod.OPTIONS) {
      response.headers[HttpHeaders.accessControlMaxAgeHeader] = cors.maxAge
          .toString();
    }
  }

  /// Returns [currentVary] with `Origin` appended, preserving any other field
  /// already listed.
  static String _resolveVaryWithOrigin(Object? currentVary) =>
      mergeVaryHeader(currentVary, 'Origin');

  static String getOrigin(APIRequest request) {
    var origin = request.headers['origin'];
    if (origin != null) return origin;

    var host = request.headers[HttpHeaders.hostHeader];
    if (host != null) {
      var scheme = request.requestedUri.scheme;

      origin = "$scheme://$host/";
      return origin;
    }

    origin = "http://localhost/";
    return origin;
  }

  /// Resolves a [payload] to an HTTP body (accepts [payload] as a [Future]).
  /// See [resolveBodySync].
  ///
  /// A JSON body is compressed with the best [compression] encoding accepted
  /// by [acceptEncoding] (defaults to the `Accept-Encoding` header of the
  /// [APIResponse.apiRequest]). If [compression] is `null`, a JSON body is
  /// always compressed with GZip (if large enough), for backward
  /// compatibility.
  static FutureOr<Object?> resolveBody(
    Object? payload,
    APIResponse apiResponse, {
    APIResponseCompression? compression,
    String? acceptEncoding,
  }) {
    if (payload == null) return null;

    if (payload is Future) {
      // Listened in its `Zone`: an error of a `Future` created inside an
      // `APIRoot.call` (an error `Zone`) is not delivered outside it.
      // The result (a value, also on error) is delivered anywhere.
      return apiResponse.runInPayloadZone(
        () => payload.then(
          (value) {
            if (value == null) return null;
            return _resolveBodyImpl(
              value,
              apiResponse,
              compression,
              acceptEncoding,
            );
          },
          onError: (e, s) {
            // The stack trace in `stackTrace`, not in the message: sent to
            // the client only in development ([sendsStackTraces]).
            return apiResponse.asError(error: 'ERROR: $e', stackTrace: s);
          },
        ),
      );
    }

    return _resolveBodyImpl(payload, apiResponse, compression, acceptEncoding);
  }

  /// Resolves a [payload] to an HTTP body (Does NOT accept [payload] as a [Future]).
  /// See [resolveBody].
  static Object? resolveBodySync(
    Object? payload,
    APIResponse apiResponse, {
    APIResponseCompression? compression,
    String? acceptEncoding,
  }) {
    if (payload == null) return null;

    if (payload is Future) {
      throw ArgumentError(
        "`payload` can't be a `Future`. Use `resolveBody` for asynchronous call.",
      );
    }

    return _resolveBodyImpl(payload, apiResponse, compression, acceptEncoding);
  }

  static Object? _resolveBodyImpl(
    Object payload,
    APIResponse apiResponse,
    APIResponseCompression? compression,
    String? acceptEncoding,
  ) {
    var apiRequestMethod = apiResponse.apiRequest?.method;

    if (apiRequestMethod == APIRequestMethod.HEAD) {
      return null;
    }

    if (payload is String) {
      apiResponse.payloadMimeType ??= resolveBestTextMimeType(
        payload,
        apiResponse.payloadFileExtension,
      );
      return payload;
    }

    if (payload is List<int> &&
        !(apiResponse.payloadMimeType?.isJSON ?? false)) {
      apiResponse.payloadMimeType ??=
          lookupMimeType(
            apiResponse.payloadFileExtension ?? 'bytes',
            headerBytes: payload,
          ) ??
          'application/octet-stream';
      return payload;
    }

    if (payload is Stream<List<int>>) {
      apiResponse.payloadMimeType ??=
          lookupMimeType(apiResponse.payloadFileExtension ?? 'bytes') ??
          'application/octet-stream';

      return payload;
    }

    if (payload is DateTime || payload is Time) {
      apiResponse.payloadMimeType ??=
          lookupMimeType(apiResponse.payloadFileExtension ?? 'text') ??
          'text/plain';
      return payload.toString();
    }

    final jsonEncodeInit = DateTime.now();

    try {
      // Note: `jsonBytes` may be compressed (Brotli or GZip).
      var jsonBytes = _jsonEncodePayload(
        apiResponse,
        payload,
        compression,
        acceptEncoding,
      );
      var jsonEncodeTime = DateTime.now().difference(jsonEncodeInit);

      apiResponse.setMetric('API-Response-JSON', duration: jsonEncodeTime);

      apiResponse.payloadMimeType ??= 'application/json';
      return jsonBytes;
    } on OutOfMemoryError catch (e, s) {
      var msg = "`OutOfMemoryError` while encoding payload to JSON!";
      _log.severe(msg, e, s);
      return apiResponse.asError(error: '** $msg\n$e', stackTrace: s);
    } catch (e, s) {
      var msg = "ERROR while encoding payload to JSON!";
      _log.severe(msg, e, s);
      return apiResponse.asError(error: '** $msg\n$e', stackTrace: s);
    }
  }

  /// Encodes the given [payload] to JSON and writes it to an [AutoCompressSink].
  ///
  /// Returns either raw JSON bytes or compressed (Brotli or GZip) JSON bytes.
  /// See [resolveBody].
  static Uint8List _jsonEncodePayload(
    APIResponse<dynamic> apiResponse,
    payload,
    APIResponseCompression? compression,
    String? acceptEncoding,
  ) {
    final apiRequest = apiResponse.apiRequest;

    final encodeInit = DateTime.now();

    final AutoCompressSink bytesSink;
    if (compression == null) {
      bytesSink = AutoGZipSink();
    } else {
      acceptEncoding ??= apiRequest?.getHeader(
        HttpHeaders.acceptEncodingHeader,
      );

      bytesSink = AutoCompressSink(
        encoding: compression.resolveEncoding(acceptEncoding),
        minCompressLength: compression.minLength,
        gzipLevel: compression.gzipLevel,
        brotliQuality: compression.brotliQuality,
      );
    }

    if (apiRequest != null) {
      final routeHandler = apiRequest.routeHandler;
      if (routeHandler != null) {
        var accessRules = routeHandler.entityAccessRules;
        if (!accessRules.isInnocuous) {
          Json.encodeToSink(
            payload,
            bytesSink,
            toEncodableProvider: (o) => accessRules.toJsonEncodable(
              apiRequest,
              Json.defaultToEncodableJsonProvider(),
              o,
            ),
          );

          return _resolveJsonEncodePayloadBytes(
            apiResponse,
            bytesSink,
            encodeInit,
            compression,
          );
        }
      }
    }

    Json.encodeToSink(
      payload,
      bytesSink,
      toEncodable: ReflectionFactory.toJsonEncodable,
    );

    return _resolveJsonEncodePayloadBytes(
      apiResponse,
      bytesSink,
      encodeInit,
      compression,
    );
  }

  /// Finalizes the JSON encoding and returns the resulting bytes.
  ///
  /// Closes the [bytesSink] and collects the output.
  /// If a compression was applied, adds the headers to [apiResponse]
  /// (see [defineContentEncodingHeaders]), and `Vary: Accept-Encoding`
  /// if [compression] is provided.
  static Uint8List _resolveJsonEncodePayloadBytes(
    APIResponse<dynamic> apiResponse,
    AutoCompressSink bytesSink,
    DateTime encodeInit,
    APIResponseCompression? compression,
  ) {
    bytesSink.close();

    final bytes = bytesSink.toBytes();

    final activeEncoding = bytesSink.activeEncoding;

    if (activeEncoding != null) {
      var inputLength = bytesSink.inputLength;
      var compressionCapacity = bytesSink.capacity;

      defineContentEncodingHeaders(
        apiResponse.headers,
        encoding: activeEncoding,
        bodyLength: inputLength,
        compressedBodyLength: bytes.length,
        compressionCapacity: compressionCapacity,
        initTime: encodeInit,
        serverTimingEntryName: 'obj-json-${activeEncoding.headerValue}',
      );

      if (compression != null) {
        apiResponse.headers[HttpHeaders.varyHeader] = mergeVaryHeader(
          apiResponse.headers[HttpHeaders.varyHeader],
          'Accept-Encoding',
        );
      }
    }

    return bytes;
  }

  static final RegExp _htmlTag = RegExp(r'<\w+.*?>');

  static String resolveBestTextMimeType(String text, [String? fileExtension]) {
    if (fileExtension != null && fileExtension.isNotEmpty) {
      var mimeType = lookupMimeType(fileExtension);
      if (mimeType != null) {
        return mimeType;
      }
    }

    if (text.contains('<')) {
      if (_htmlTag.hasMatch(text)) {
        return 'text/html';
      }
    }

    return 'text/plain';
  }

  @override
  String toString() {
    var serverResponseDelayStr = serverResponseDelay != null
        ? ', serverResponseDelay: ${serverResponseDelay!.toStringUnit()}'
        : '';

    var domainsStr = domainsRoots.isNotEmpty
        ? ', domains: [${domainsRoots.entries.map((e) {
            var key = e.key;
            var val = e.value;

            return '${key is RegExp ? 'r/${key.pattern}/' : '`$key`'}=${val.path}';
          }).join(' ; ')}]'
        : '';

    var secureStr = securePort < 10
        ? ''
        : ', securePort: $securePort, '
              'letsEncrypt: $letsEncrypt'
              '${(letsEncrypt ? (letsEncryptProduction ? ' @production' : ' @staging') : '')}, '
              'letsEncryptDirectory: ${letsEncryptDirectory?.path}';

    return 'APIServer[${BonesAPI.VERSION}]{ '
        'apiRoot: ${apiRoot.name}[${apiRoot.version}] (${apiRoot.runtimeTypeNameUnsafe}), '
        'address: $address, '
        'port: $port$serverResponseDelayStr$secureStr, '
        'totalWorkers: $totalWorkers, '
        'cacheStaticFilesResponses: $cacheStaticFilesResponses, '
        'hotReload: $hotReload (${APIHotReload.get().isEnabled ? 'enabled' : 'disabled'}), '
        'cookieless: $cookieless, '
        'SESSIONID: $useSessionID, '
        'started: $isStarted, '
        'stopped: $isStopped$domainsStr '
        '}';
  }

  /// Creates an [APIServer] with [apiRoot].
  static APIServer create(
    APIRoot apiRoot, [
    List<String> args = const <String>[],
    int argsOffset = 0,
  ]) {
    if (argsOffset > args.length) {
      argsOffset = args.length;
    }

    if (argsOffset > 0) {
      args = args.sublist(argsOffset);
    }

    String address;
    int port;
    var hotReload = false;
    String? configFile;

    if (args.isEmpty) {
      address = 'localhost';
      port = 8080;
    } else if (args.length == 1) {
      var a = args[0];
      var p = int.tryParse(a);

      if (p != null) {
        if (p >= 80) {
          address = 'localhost';
          port = p;
        } else {
          address = '$p';
          port = 8080;
        }
      } else {
        address = a;
        port = 8080;
      }
    } else {
      address = _parseArg(args, 'address', 'a', 'localhost', 0);
      port = int.parse(_parseArg(args, 'port', 'p', '8080', 1));

      var hotReloadStr = _parseArg(
        args,
        'hotreload',
        'r',
        'false',
        2,
        flag: true,
      ).toLowerCase();

      hotReload = hotReloadStr == 'true' || hotReloadStr == 'hotreload';

      configFile = _parseArg(args, 'config', 'i', 'api-local.yaml', 3);
    }

    if (configFile != null) {
      var apiConfig = APIConfig.fromSync(configFile);
      if (apiConfig != null) {
        apiRoot.apiConfig = apiConfig;
      }
    }

    var apiServer = APIServer(apiRoot, address, port, hotReload: hotReload);

    return apiServer;
  }

  /// Runs [apiRoot] and returns the [APIServer].
  static Future<APIServer> run(
    APIRoot apiRoot,
    List<String> args, {
    int argsOffset = 0,
    bool verbose = false,
  }) async {
    var apiServer = create(apiRoot, args, argsOffset);

    await apiServer.start();

    if (verbose) {
      print('\nRunning: $apiServer\n');
      print('${apiRoot.apiConfig}\n');
      print('URL: ${apiServer.apiInfoURL}\n');
    }

    return apiServer;
  }

  static String _parseArg(
    List<String> args,
    String name,
    String abbrev,
    String def,
    int index, {
    bool flag = false,
  }) {
    if (args.isEmpty) return def;

    for (var i = 0; i < args.length; ++i) {
      var a = args[i];

      if (i < args.length - 1 &&
          (a == '--$name' || a == '-$name' || a == '-$abbrev')) {
        if (!flag) {
          var v = args[i + 1];
          return v;
        } else {
          return 'true';
        }
      }
    }

    if (index < args.length) {
      var val = args[index];
      if (val.startsWith('-')) return def;

      if (index > 0) {
        var prev = args[index - 1];
        return prev.startsWith('-') ? def : val;
      } else {
        return val;
      }
    }

    return def;
  }

  static String resolveServerTiming(
    Map<String, APIMetric> metrics, [
    String? serverTiming,
  ]) {
    var s = StringBuffer();

    if (serverTiming != null) {
      serverTiming = serverTiming.trim();
      if (serverTiming.isNotEmpty) {
        s.write(serverTiming);
      }
    }

    for (var e in metrics.entries) {
      var metric = e.value;

      if (s.isNotEmpty) {
        s.write(', ');
      }

      s.write(e.key);

      var duration = metric.duration;
      if (duration != null) {
        s.write(';dur=');
        var ms = duration.inMicroseconds / 1000;
        s.write(ms);
      }

      var description = metric.description;
      if (description != null &&
          description.isNotEmpty &&
          !description.contains('"')) {
        s.write(';desc="');
        s.write(description);
        s.write('"');
      }

      var n = metric.n;
      if (n != null) {
        s.write(';int=');
        s.write(n);
      }
    }

    return s.toString();
  }
}

final class APIServerWorker extends _APIServerBase {
  static final _log = logging.Logger('APIServerWorker');

  final int workerIndex;

  bool get isMainWorker => workerIndex == 0;

  bool get isAuxiliaryWorker => !isMainWorker;

  APIServerWorker(
    this.workerIndex,
    super.apiRoot, {
    required super.name,
    required super.version,
    super.address,
    super.port,
    super.securePort,
    super.domains,
    super.letsEncryptDirectory,
    super.letsEncrypt,
    super.letsEncryptProduction,
    super.allowRequestLetsEncryptCertificate,
    super.hotReload,
    super.totalWorkers,
    super.cookieless,
    super.useSessionID,
    super.apiCacheControl,
    super.staticFilesCacheControl,
    super.longLivedStaticFilesCacheControl,
    super.longLivedStaticFilesCached,
    super.crossOrigin,
    super.cacheStaticFilesResponses,
    super.staticFilesCacheMaxMemorySize,
    super.staticFilesCacheMaxContentLength,
    super.maxPayloadLength,
    super.decompressPayload,
    super.compressionEncodings,
    super.brotliQuality,
    super.serverResponseDelay,
    super.logToConsole,
    super.logQueue,
  }) {
    _configureAPIRoot(apiRoot);
  }

  void _configureAPIRoot(APIRoot apiRoot) {
    apiRoot.posApiRequestHandlers.add(_handleStaticFiles);
  }

  FutureOr<APIResponse<T>?> _handleStaticFiles<T>(
    APIRoot apiRoot,
    APIRequest apiRequest,
  ) {
    if (domainsRoots.isEmpty) return null;

    for (var e in domainsRoots.entries) {
      if (apiRequest.matchesHostname(e.key)) {
        return _serveFile<T>(apiRequest, e.value);
      }
    }

    return null;
  }

  FutureOr<APIResponse<T>> _serveFile<T>(
    APIRequest apiRequest,
    Directory rootDirectory,
  ) {
    var staticHandler = _getDirectoryStaticHandler(rootDirectory);

    return staticHandler(apiRequest.toRequest())
        .resolveMapped((response) => _APIResponseStaticFile<T>(response));
  }

  /// Cache of the static-files [Handler] of each root directory (keyed by
  /// [Directory.path]), filled by [_getDirectoryStaticHandler]. A handler
  /// (and its response cache) is built once per directory and reused, rather
  /// than rebuilt (and its cache lost) on each request.
  final Map<String, Handler> _directoriesStaticHandlersCache =
      <String, Handler>{};

  Handler _getDirectoryStaticHandler(Directory rootDirectory) =>
      _directoriesStaticHandlersCache[rootDirectory.path] ??=
          _createDirectoryHandler(rootDirectory);

  APIServerResponseCache? _responseCache;

  /// Cache of [responseCompression] (a getter that builds a new
  /// [APIResponseCompression] on each read), used by
  /// [_createDirectoryHandler] and by [_disposeAndCompressResponse] for every
  /// API response. The fields it's built from are `final`, so it's resolved
  /// once (lazily, on first use).
  late final APIResponseCompression _responseCompressionCache =
      responseCompression;

  Handler _createDirectoryHandler(Directory rootDirectory) {
    rootDirectory = Directory(pack_path.normalize(rootDirectory.absolute.path));

    // Outermost: blocks `.aliases` requests and rewrites aliased paths
    // to their physical path, so the cache and headers see the real file.
    var aliases = StaticFilesAliases(
      rootDirectory,
      decorateResponse: (request, response) =>
          _configureStaticFilesHeaders(rootDirectory, request, response),
    );

    var pipeline = const Pipeline().addMiddleware(aliases.middleware);

    var compression = _responseCompressionCache;

    APIResponseCompression Function(Request request, Response response)?
    resolveCompression;

    if (cacheStaticFilesResponses) {
      // Allow higher compression if the `Response`s are being cached
      // (compressed once):
      var cachedCompression = compression.copyWith(
        gzipLevel: 7,
        brotliQuality: math.max(compression.brotliQuality, 9),
      );

      var responseCache = _responseCache = APIServerResponseCache(
        maxMemorySize: staticFilesCacheMaxMemorySize,
        maxContentLength: staticFilesCacheMaxContentLength,
        compression: cachedCompression,
      );

      pipeline = pipeline.addMiddleware(responseCache.middleware);

      // Not cached (e.g., too large): compressed on each request.
      resolveCompression = (request, response) =>
          responseCache.isCacheable(request, response)
          ? cachedCompression
          : compression;
    }

    pipeline = pipeline
        .addMiddleware(
          createCompressionMiddleware(
            compression: compression,
            resolveCompression: resolveCompression,
            addCompressionRatioHeader: true,
            addServerTiming: true,
          ),
        )
        .addMiddleware(
          (innerHandler) =>
              _staticFilesHeadersMiddleware(rootDirectory, innerHandler),
        );

    var handler = pipeline.addHandler(
      createStaticHandler(rootDirectory.path, defaultDocument: 'index.html'),
    );

    return handler;
  }

  Handler _staticFilesHeadersMiddleware(
    Directory rootDirectory,
    Handler innerHandler,
  ) => (request) {
    return Future.sync(() => innerHandler(request)).then(
      (response) =>
          _configureStaticFilesHeaders(rootDirectory, request, response),
    );
  };

  Response _configureStaticFilesHeaders(
    Directory rootDirectory,
    Request request,
    Response response,
  ) {
    response = removeStaticFileCookies(response);

    var headers = <String, String>{};

    if (cookieless) {
      headers[APIServer.headerXCookielessServer] =
          APIServer.headerXCookielessServerValue;
    }

    var statusCode = response.statusCode;
    if (statusCode < 200 || statusCode > 299) {
      return response.change(
        headers: headers.isNotEmpty ? headers : null,
        context: _buildResponseContext(rootDirectory, request, response),
      );
    }

    var cacheControl = staticFilesCacheControl;

    if (longLivedStaticFilesCached.isNotEmpty &&
        isLongLivedStaticFileCached(request.url.path)) {
      cacheControl = longLivedStaticFilesCacheControl;
    }

    if (cacheControl.isNotEmpty) {
      headers[HttpHeaders.cacheControlHeader] = cacheControl;
    }

    headers[HttpHeaders.serverHeader] = serverName;

    _addCrossOriginPolicies(response, headers);

    return response.change(
      headers: headers,
      context: _buildResponseContext(rootDirectory, request, response),
    );
  }

  /// Removes any `Set-Cookie` from a static file [response] when [cookieless]
  /// is on, returning [response] untouched otherwise.
  ///
  /// A [cookieless] server must not set a cookie in a static file response
  /// either, and a static file response is built by the `shelf` handler,
  /// never passing through the API response builder that drops it.
  ///
  /// Called again right before the [Response] is handed over, since a
  /// `Set-Cookie` can be introduced after the headers are configured.
  Response removeStaticFileCookies(Response response) {
    if (!cookieless) return response;

    // `Response.headers` is case-insensitive and unmodifiable, so the header
    // is removed through `change`, where a `null` value drops the entry:
    if (!response.headers.containsKey(HttpHeaders.setCookieHeader)) {
      return response;
    }

    return response.change(headers: {HttpHeaders.setCookieHeader: null});
  }

  /// Adds the configured cross-origin isolation headers to [headers].
  ///
  /// `COOP` and `COEP` are only sent for `text/html` responses, since they are
  /// document headers, while `CORP` applies to every static file.
  ///
  /// See [APICrossOriginPolicies].
  void _addCrossOriginPolicies(Response response, Map<String, String> headers) {
    var policies = crossOrigin.staticFiles;

    var resourcePolicy = policies.resourcePolicy;
    if (resourcePolicy.isNotEmpty) {
      headers[APICrossOriginPolicies.headerResourcePolicy] = resourcePolicy;
    }

    if (!_isHTMLDocumentResponse(response)) return;

    var openerPolicy = policies.openerPolicy;
    if (openerPolicy.isNotEmpty) {
      headers[APICrossOriginPolicies.headerOpenerPolicy] = openerPolicy;
    }

    var embedderPolicy = policies.embedderPolicy;
    if (embedderPolicy.isNotEmpty) {
      headers[APICrossOriginPolicies.headerEmbedderPolicy] = embedderPolicy;
    }
  }

  static bool _isHTMLDocumentResponse(Response response) {
    var contentType = response.headers[HttpHeaders.contentTypeHeader];
    if (contentType == null) return false;

    return contentType.trimLeft().toLowerCase().startsWith('text/html');
  }

  /// Returns `true` if [filePath] matches any pattern in [longLivedStaticFilesCached].
  bool isLongLivedStaticFileCached(String filePath) {
    if (!filePath.startsWith('/')) {
      filePath = '/$filePath';
    }

    return longLivedStaticFilesCached.any((p) {
      if (p is RegExp) {
        return p.hasMatch(filePath);
      } else {
        return filePath == p.toString();
      }
    });
  }

  Map<String, Object>? _buildResponseContext(
    Directory rootDirectory,
    Request request,
    Response response,
  ) {
    var fileResolved = _resolveStaticFile(rootDirectory, request, response);
    if (fileResolved == null) return null;

    var file = fileResolved.file;
    var fileNotFound = fileResolved.fileNotFound;

    return {'file': ?file, 'file_not_found': ?fileNotFound};
  }

  ({File? file, File? fileNotFound})? _resolveStaticFile(
    Directory rootDirectory,
    Request request,
    Response response,
  ) {
    final responseContext = response.context;

    var contextFile = responseContext['shelf_static:file'];
    var contextFileNotFound = responseContext['shelf_static:file_not_found'];

    if (contextFile is File) {
      return (file: contextFile, fileNotFound: null);
    } else if (contextFileNotFound is File) {
      return (file: null, fileNotFound: contextFileNotFound);
    }

    var filePath = pack_path.join(rootDirectory.path, request.url.path);
    filePath = pack_path.normalize(filePath);

    var file = File(filePath).absolute;
    var stat = file.statSync();
    var fileFound = false;

    if (stat.type == FileSystemEntityType.file) {
      fileFound = true;
    } else if (stat.type == FileSystemEntityType.directory) {
      var file2 = File(pack_path.join(file.path, 'index.html'));
      var stat2 = file2.statSync();

      if (stat2.type == FileSystemEntityType.file) {
        file = file2;
        fileFound = true;
      }
    }

    if (!pack_path.isWithin(rootDirectory.path, file.path)) {
      return null;
    }

    if (fileFound) {
      return (file: file, fileNotFound: null);
    } else {
      return (file: null, fileNotFound: file);
    }
  }

  bool get hasMultipleWorkers => totalWorkers > 1;

  String get workerDebugName => 'APIServerWorker#$id';

  Future<(Isolate?, PortListener?, SendPort?, Future<bool>?)>
  spawnIsolate() async {
    if (_started) {
      return (null, null, null, null);
    }

    final workerDebugName = this.workerDebugName;

    var spawnPort = ReceivePort('$workerDebugName:spawnPort');

    var spawnPortListener = PortListener(spawnPort);

    var resumePortAsync = spawnPortListener.next();

    final isolate = await Isolate.spawn(_isolateInit, (
      worker: this,
      mainWorkerPort: spawnPort.sendPort,
    ), debugName: workerDebugName);

    var exitPort = ReceivePort();
    var completer = Completer<bool>();
    exitPort.listen((_) => completer.complete(true));
    isolate.addOnExitListener(exitPort.sendPort);

    SendPort resumePort = await resumePortAsync;

    return (isolate, spawnPortListener, resumePort, completer.future);
  }

  static void _isolateInit(
    ({APIServerWorker worker, SendPort mainWorkerPort}) params,
  ) async {
    final worker = params.worker;
    final mainWorkerPort = params.mainWorkerPort;

    // The `apiRoot` is a copy: initialized in this `Isolate` (its calls'
    // zones forked from this one, not from the first request's).
    worker.apiRoot.initializeIsolateCopy();

    final workerDebugName = worker.workerDebugName;

    var resumePort = ReceivePort('$workerDebugName:resumePort');

    _log.info("Waiting main `APIServerWorker` to start...");

    var resumeAsync = resumePort.first;
    mainWorkerPort.send(resumePort.sendPort);
    var resume = await resumeAsync;

    assert(resume == 'resume');

    await worker.start();

    mainWorkerPort.send("confirm");
  }

  static const _logSectionOpen =
      '\n<<<<<======================================================================<<<<<';
  static const _logSectionClose =
      '\n>>>>>======================================================================>>>>>';

  late HttpServer _httpServer;

  HttpServer? _httpSecureServer;

  @override
  Future<bool> _startImpl() async {
    var appliedProps = apiConfig?.applyProperties();

    // Each worker isolate has its own pool: sized by the total of workers.
    configureCompressionIsolatePool(totalWorkers: totalWorkers);

    if (this.logToConsole) {
      _log.handler.logToConsole();

      _log.info("Activated `logToConsole` from `APIServer`.");
    }

    if (!logQueue) {
      LoggerHandler.disableLogQueue();

      _log.info("Disabled `LoggerHandler` flush queue.");
    }

    {
      var isLoggingAll = LoggerHandler.getLogAllTo() != null;
      var isLoggingToConsole = LoggerHandler.getLogToConsole();
      var isLoggingError = LoggerHandler.root.getLogErrorTo() != null;
      var isLoggingDB = LoggerHandler.root.getLogDbTo() != null;

      _log.info(
        "LOGGING> toConsole: $isLoggingToConsole ; all: $isLoggingAll ; error: $isLoggingError ; db: $isLoggingDB",
      );
    }

    if (appliedProps != null && appliedProps.isNotEmpty) {
      _log.info("Applied properties to `APIPlatform`:");
      for (var e in appliedProps.entries) {
        _log.info("  -- ${e.key}: ${e.value}");
      }
    }

    _log.info("Starting...$_logSectionOpen");

    return _startServersAndInitializeAPIRoot().then((ok) {
      _log.info("Started: ${ok ? 'OK' : 'Fail'}$_logSectionClose");

      return _log.flushMessages().then((_) => ok);
    });
  }

  /// Starts the HTTP(S) servers (Let's Encrypt or normal) and hot reload,
  /// then initializes the [apiRoot]. Returns whether the [apiRoot] loaded
  /// `OK`. Called by [_startImpl], which wraps it with the start log section.
  Future<bool> _startServersAndInitializeAPIRoot() async {
    if (isAuxiliaryWorker) {
      DBAdapter.enableAuxiliaryMode();
    }

    if (canUseLetsEncrypt) {
      await _startLetsEncrypt();
    } else {
      await _startNormal();
    }

    if (hotReload) {
      await APIHotReload.get().enable();
    }

    if (cookieless) {
      _log.info(
        'Cookieless Server: all cookies disabled! (NO `${APIServer.sessionIDCookieName}`)',
      );
    } else if (useSessionID) {
      _log.info('Using `${APIServer.sessionIDCookieName}` cookies.');
    }

    var workerInfo = totalWorkers > 1
        ? '[${isMainWorker ? 'main' : 'auxiliary'} worker#$workerIndex/$totalWorkers]'
        : '';

    _log.info('Started HTTP Server$workerInfo at: $address:$port');

    _log.info('Initializing APIRoot$workerInfo `${apiRoot.name}`...');

    return apiRoot.ensureInitialized().then((result) {
      var modules = apiRoot.modules;
      _log.info('Loaded modules: ${modules.map((e) => e.name).toList()}');

      if (!result.ok) {
        _log.severe('Error loading APIRoot: ${apiRoot.name}');

        if (result.error != null) {
          _log.severe(result.error, result.stackTrace);
        }
      }

      return result.ok;
    });
  }

  Future<void> _startNormal() async {
    try {
      _httpServer = await shelf_io.serve(
        _process,
        address,
        port,
        shared: hasMultipleWorkers,
      );
    } catch (e, s) {
      _log.severe("Can't start `APIServer` at: $address:$port", e, s);
      rethrow;
    }

    _configureServer(_httpServer);
  }

  void _configureServer(HttpServer server) {
    // Enable built-in [HttpServer] gzip (only for responses without
    // a `Content-Encoding`, like the ones too small for `compressResponse`),
    // unless GZip was disabled in `compressionEncodings`:
    server.autoCompress = compressionEncodings.contains(
      APIContentEncoding.gzip,
    );
  }

  void _letsEncryptLogger(
    String level,
    Object? message,
    Object? error,
    StackTrace? stackTrace,
  ) {
    switch (level) {
      case 'INFO':
        {
          _logLetsEncrypt.info(message, error, stackTrace);
        }
      case 'WARNING':
        {
          _logLetsEncrypt.warning(message, error, stackTrace);
        }
      case 'ERROR':
        {
          _logLetsEncrypt.severe(message, error, stackTrace);
        }
      default:
        {
          var logLevel =
              logging.Level.LEVELS.firstWhereOrNull(
                (e) => equalsIgnoreAsciiCase(e.name, level),
              ) ??
              logging.Level.INFO;

          _logLetsEncrypt.log(logLevel, message, error, stackTrace);
        }
    }
  }

  /// Called only if [canUseLetsEncrypt] (with a [letsEncryptDirectory]).
  Future<void> _startLetsEncrypt() async {
    var letsEncryptDirectory = this.letsEncryptDirectory!;

    // Resolved (and created) by the constructor: missing only if removed
    // after it.
    if (!letsEncryptDirectory.existsSync()) {
      throw StateError(
        "Let's Encrypt directory doesn't exists: $letsEncryptDirectory",
      );
    }

    _log.info("Let's Encrypt directory: ${letsEncryptDirectory.path}");

    final certificatesHandler = CertificatesHandlerIO(letsEncryptDirectory);

    final LetsEncrypt letsEncrypt = LetsEncrypt(
      port: port,
      securePort: securePort,
      bindingAddress: address,
      certificatesHandler,
      production: letsEncryptProduction,
      log: _letsEncryptLogger,
    );

    var pipeline = const Pipeline().addMiddleware(_redirectToHttpsMiddleware);

    var handler = pipeline.addHandler(_process);

    final configDomains = this.domains;
    var configDomainsEmails = configDomains.map((d) => 'contact@$d').toList();

    var domains = Domain.fromDomainsNamesAndEmails(
      configDomains,
      configDomainsEmails,
    );

    _log.info("Let's Encrypt domains: $configDomains");

    if (!allowRequestLetsEncryptCertificate) {
      _log.warning("NOT allowed to request Let's Encrypt certificates!");
    }

    var servers = await letsEncrypt.startServer(
      handler,
      domains,
      requestCertificate: allowRequestLetsEncryptCertificate,
      checkCertificate: letsEncryptProduction,
      shared: hasMultipleWorkers,
    );

    var httpServer = servers.http;
    var httpSecureServer = servers.https;

    _httpServer = httpServer;
    _httpSecureServer = httpSecureServer;

    _configureServer(httpServer);
    _configureServer(httpSecureServer);
  }

  Handler _redirectToHttpsMiddleware(Handler innerHandler) {
    return (request) {
      var requestedUri = request.requestedUri;

      if (requestedUri.scheme == 'http' &&
          !requestedUri.path.contains('/.well-known/acme-challenge/')) {
        final domains = this.domains;
        if (domains.contains(requestedUri.host)) {
          var secureUri = requestedUri.replace(scheme: 'https');
          return Response.seeOther(secureUri);
        }
      }

      return innerHandler(request);
    };
  }

  @override
  Future<void> _stopImpl() async {
    apiRoot.close();

    await _httpServer.close();

    if (_httpSecureServer != null) {
      await _httpSecureServer!.close();
    }

    _responseCache?.clear();
  }

  FutureOr<Response> _process(Request request) {
    APIRequest? apiRequest;
    try {
      return APIServer.toAPIRequest(
        request,
        cookieless: cookieless,
        useSessionID: useSessionID,
        maxPayloadLength: maxPayloadLength,
        decompressPayload: decompressPayload,
      ).then(
        (apiReq) {
          apiRequest = apiReq;
          return _processAPIRequest(request, apiReq);
        },
        onError: (e, s) {
          return _errorResponse(request, apiRequest, e, s);
        },
      );
    } catch (e, s) {
      return _errorResponse(request, apiRequest, e, s);
    }
  }

  FutureOr<Response> _processAPIRequest(
    Request request,
    APIRequest apiRequest,
  ) {
    if (_starting) {
      return _processWhileInitializing(request, apiRequest);
    }

    try {
      if (apiRequest.method == APIRequestMethod.OPTIONS) {
        return _processOPTIONSRequest(request, apiRequest);
      } else {
        return _processCall(request, apiRequest);
      }
    } catch (e, s) {
      return _errorResponse(request, apiRequest, e, s);
    }
  }

  static const initializationTimeout = Duration(seconds: 20);

  FutureOr<Response> _processWhileInitializing(
    Request request,
    APIRequest apiRequest,
  ) {
    final startAsync = _startAsync;

    // If is starting and there's no `_startAsync`,
    // he server failed to initialize and to handle its error.
    if (startAsync == null) {
      return Response.internalServerError(body: 'Server not available.');
    }

    return startAsync
        .timeout(initializationTimeout, onTimeout: () => false)
        .then((ok) {
          if (ok && !_starting) {
            apiRequest.setMetric(
              'APIServerWorker-initialization',
              duration: apiRequest.elapsedTime,
            );
            return _processAPIRequest(request, apiRequest);
          }

          return Response(
            HttpStatus.serviceUnavailable,
            body: 'Server is still initializing. Please try again later.',
          );
        });
  }

  /// Logs an [error] raised while processing [request] and returns a `500`
  /// [Response] describing it. Used by [_process] and [_processAPIRequest]
  /// for errors thrown outside the route call (errors of the route itself
  /// become an [APIResponse.error] in [_processCall]).
  Response _errorResponse(
    Request request,
    APIRequest? apiRequest,
    Object error,
    StackTrace stack,
  ) {
    var requestStr = apiRequest ?? _requestToString(request);

    var message = 'ERROR processing request:\n\n$requestStr';
    _log.severe(message, error, stack);

    // The stack trace (logged above) only in development: it exposes the
    // server's code and paths to the client.
    var stackStr = sendsStackTraces ? '\n$stack' : '';

    return Response.internalServerError(body: '$message\n\n$error$stackStr');
  }

  /// [request] (not converted to an [APIRequest]) for [_errorResponse]'s log
  /// and response body: its query string's values and sensitive headers
  /// masked, as [APIRequest.toString] ([APIRequest.uriToLogString],
  /// [APIRequest.maskHeaders]).
  String _requestToString(Request request) {
    var s = StringBuffer();
    s.write('METHOD: ');
    s.write(request.method);
    s.write('\n');

    s.write('URI: ');
    s.write(APIRequest.uriToLogString(request.requestedUri));
    s.write('\n');

    if (request.contentLength != null) {
      s.write('Content-Length: ');
      s.write(request.contentLength);
      s.write('\n');
    }

    s.write('HEADERS:\n');
    for (var e in APIRequest.maskHeaders(request.headers).entries) {
      s.write('  - ');
      s.write(e.key);
      s.write(': ');
      s.write(e.value);
      s.write('\n');
    }

    return s.toString();
  }

  FutureOr<Response> _processOPTIONSRequest(
    Request request,
    APIRequest apiRequest,
  ) {
    APIResponse apiResponse;

    if (!apiRoot.acceptsRequest(apiRequest)) {
      apiResponse = APIResponse.notFound();
    } else {
      apiResponse = APIResponse.ok('');
    }

    return _processAPIResponse(request, apiRequest, apiResponse);
  }

  FutureOr<Response> _processCall(Request request, APIRequest apiRequest) {
    FutureOr<APIResponse> apiResponse;

    try {
      apiResponse = apiRoot.call(apiRequest);
      if (apiResponse is Future<APIResponse>) {
        apiResponse = apiResponse.catchError((e, s) {
          return APIResponse.error(error: e, stackTrace: s);
        });
      }
    } catch (e, s) {
      apiResponse = APIResponse.error(error: e, stackTrace: s);
    }

    return apiResponse.resolveMapped(
      (res) => _processAPIResponse(request, apiRequest, res),
    );
  }

  FutureOr<Response> _processAPIResponse(
    Request request,
    APIRequest apiRequest,
    APIResponse apiResponse,
  ) {
    // The only place the `CORS` headers of an API response are set (the
    // headers built later by `_resolveAPIResponseHeaders` are read from this
    // `apiResponse`). Use the configured `CORS`, not the [APIResponse]
    // defaults, so that a header this server is configured to omit is not
    // added.
    APIServer.setCORS(apiRequest, apiResponse, cors: crossOrigin.api);

    if (apiResponse is _APIResponseStaticFile) {
      // Later checkpoint: the last handover of a static file `Response`.
      return removeStaticFileCookies(apiResponse.fileResponse);
    }

    var retPayload = _resolveBody(apiResponse.payload, apiResponse);

    final serverResponseDelay = this.serverResponseDelay;
    if (serverResponseDelay != null && !serverResponseDelay.isNegative) {
      final retPayloadOrig = retPayload;

      _log.info(
        "[DEV] Response #${apiRequest.id} delayed in ${serverResponseDelay.toStringUnit()}: ${APIRequest.uriToLogString(apiRequest.requestedUri)}",
      );

      retPayload = Future.delayed(serverResponseDelay, () async {
        var payload = await retPayloadOrig;
        return payload;
      });
    }

    return retPayload.resolveMapped((payload) {
      if (payload is APIResponse) {
        // The payload resolved to another `APIResponse` (e.g. an error
        // response from a failed payload `Future`): its status and body are
        // sent, with the headers of the original `apiResponse`.
        var apiResponse2 = payload;

        return _resolveBody(apiResponse2.payload, apiResponse2).resolveMapped(
          (payload2) => _finishResponse(
            request,
            apiRequest,
            apiResponse2,
            payload2,
            outerAPIResponse: apiResponse,
          ),
        );
      } else {
        return _finishResponse(request, apiRequest, apiResponse, payload);
      }
    });
  }

  /// Builds the final [Response] of [apiResponse] with the resolved body
  /// [payload], then disposes and compresses it.
  ///
  /// When [apiResponse] came from the payload of another response
  /// ([outerAPIResponse]), the headers are taken from [outerAPIResponse],
  /// which is disposed after the [Response] is built (it's not passed to
  /// [_disposeAndCompressResponse]). Used by [_processAPIResponse] for both
  /// cases.
  FutureOr<Response> _finishResponse(
    Request request,
    APIRequest apiRequest,
    APIResponse apiResponse,
    Object? payload, {
    APIResponse? outerAPIResponse,
  }) {
    var headers = _resolveAPIResponseHeaders(
      outerAPIResponse ?? apiResponse,
      apiRequest,
    );

    var response = _buildShelfResponse(
      request,
      apiRequest,
      apiResponse,
      headers,
      payload,
    );

    outerAPIResponse?.disposeAsync();

    return _disposeAndCompressResponse(
      apiRequest,
      apiResponse,
      request,
      response,
    );
  }

  Map<String, Object> _resolveAPIResponseHeaders(
    APIResponse<dynamic> apiResponse,
    APIRequest apiRequest,
  ) {
    var headers = <String, Object>{};

    // The `CORS` headers were already set in `apiResponse.headers` by
    // `_processAPIResponse` (copied below with the other headers).

    if (apiResponse.requiresAuthentication) {
      var type = apiResponse.authenticationType;
      if (type == null || type.trim().isEmpty) {
        type = 'Basic';
      }

      var realm = apiResponse.authenticationRealm;
      if (realm == null || realm.trim().isEmpty) {
        realm = 'API';
      }

      headers[HttpHeaders.wwwAuthenticateHeader] = '$type realm="$realm"';
    }

    for (var e in apiResponse.headers.entries) {
      var value = e.value;
      if (value != null) {
        headers[e.key] = value;
      }
    }

    headers[HttpHeaders.serverHeader] ??= serverName;

    if (apiRequest.newSession && !cookieless) {
      var setSessionID =
          '${APIServer.sessionIDCookieName}=${apiRequest.sessionID}';
      headers.setMultiValue(
        HttpHeaders.setCookieHeader,
        setSessionID,
        ignoreCase: true,
      );
    }

    var authentication = apiRequest.authentication;
    if (authentication != null) {
      var tokenKey = authentication.tokenKey;

      if (authentication.resumed ||
          _needToSendHeaderXAccessToken(apiRequest, headers, tokenKey)) {
        headers.setMultiValue(
          APIServer.headerXAccessToken,
          tokenKey,
          ignoreCase: true,
        );
      }
    }

    headers[HttpHeaders.cacheControlHeader] = apiCacheControl;

    headers[APIServer.headerXAPIServerWorker] = '$workerIndex/$totalWorkers';

    // headers['X-APIToken'] = apiRequest.credential?.token ?? '?';

    return headers;
  }

  /// Resolves the body of an API response, NOT compressed: the API
  /// responses are only compressed by [_disposeAndCompressResponse]
  /// ([compressResponse]), with the headers of the final [Response].
  static FutureOr<Object?> _resolveBody(
    Object? payload,
    APIResponse apiResponse,
  ) => APIServer.resolveBody(
    payload,
    apiResponse,
    compression: APIResponseCompression.none,
  );

  /// Same as [_resolveBody], for a non-[Future] [payload].
  static Object? _resolveBodySync(Object? payload, APIResponse apiResponse) =>
      APIServer.resolveBodySync(
        payload,
        apiResponse,
        compression: APIResponseCompression.none,
      );

  /// Disposes [apiResponse] and [apiRequest] (their `Response` is already
  /// built) and compresses [response], as accepted by [request].
  /// The last step of [_finishResponse].
  FutureOr<Response> _disposeAndCompressResponse(
    APIRequest apiRequest,
    APIResponse apiResponse,
    Request request,
    Response response,
  ) {
    apiResponse.disposeAsync();
    apiRequest.disposeAsync();

    return compressResponse(
      request,
      response,
      compression: _responseCompressionCache,
      addCompressionRatioHeader: true,
      addServerTiming: true,
    );
  }

  bool _needToSendHeaderXAccessToken(
    APIRequest apiRequest,
    Map<String, Object> headers,
    String tokenKey,
  ) {
    // The client already has the token: sent in the request's
    // `Authorization` header.
    var headerAuthorization = apiRequest.getHeader('authorization');
    var notSentByAuthentication =
        headerAuthorization == null || !headerAuthorization.contains(tokenKey);

    // Already in the response headers (e.g. set by the route):

    var headerAccessToken = headers.getMultiValue(
      APIServer.headerXAccessToken,
      ignoreCase: true,
    );
    var notSentByAccessToken =
        headerAccessToken == null || !headerAccessToken.contains(tokenKey);

    var needToSendHeaderXAccessToken =
        notSentByAuthentication && notSentByAccessToken;

    return needToSendHeaderXAccessToken;
  }

  /// Builds the `shelf` [Response] of [apiResponse]: records the final
  /// metrics (`Server-Timing`), sets the content/cache/keep-alive headers
  /// and maps [APIResponse.status] to a status code. It doesn't send
  /// anything (`shelf` does, once the handler returns).
  Response _buildShelfResponse(
    Request request,
    APIRequest apiRequest,
    APIResponse apiResponse,
    Map<String, Object> headers,
    Object? payload,
  ) {
    _setTransactionsMetrics(apiRequest, apiResponse);

    apiResponse.setMetric('API-call', duration: apiRequest.elapsedTime);

    var parsingDuration = apiRequest.parsingDuration;
    if (parsingDuration != null) {
      apiResponse.setMetric('API-request-parsing', duration: parsingDuration);
    }

    apiRequest.stopAllMetrics();
    apiResponse.stopAllMetrics();

    var contentType = apiResponse.payloadMimeType;
    if (contentType != null) {
      headers[HttpHeaders.contentTypeHeader] = contentType.toString();
    }

    var etag = apiResponse.payloadETag;
    if (etag != null) {
      headers[HttpHeaders.etagHeader] = etag.toString();
    }

    var cacheControl = apiResponse.cacheControl;
    if (cacheControl != null) {
      headers[HttpHeaders.cacheControlHeader] = cacheControl.toString();
    }

    if (apiRequest.keepAlive && !apiResponse.isBadRequest) {
      var timeout = apiResponse.keepAliveTimeout.inSeconds.clamp(0, 3600);
      var max = apiResponse.keepAliveMaxRequests.clamp(0, 1000000);

      headers[HttpHeaders.connectionHeader] = 'Keep-Alive';
      headers[APIServer.headerKeepAlive] = 'timeout=$timeout, max=$max';
    }

    var allMetrics = apiRequest.hasMetrics
        ? CombinedMapView([apiRequest.metrics, apiResponse.metrics])
        : apiResponse.metrics;

    headers[APIServer.headerServerTiming] = APIServer.resolveServerTiming(
      allMetrics,
      headers[APIServer.headerServerTiming]?.toString(),
    );

    if (cookieless) {
      headers.remove(HttpHeaders.setCookieHeader);
      headers[APIServer.headerXCookielessServer] =
          APIServer.headerXCookielessServerValue;
    }

    switch (apiResponse.status) {
      case APIResponseStatus.OK:
        return Response.ok(payload, headers: headers);
      case APIResponseStatus.NOT_FOUND:
        return Response.notFound(payload, headers: headers);
      case APIResponseStatus.NOT_MODIFIED:
        {
          headers.remove(APIServer.headerContentLength);
          return Response.notModified(headers: headers);
        }
      case APIResponseStatus.UNAUTHORIZED:
        {
          var wwwAuthenticate = headers.getAsString(
            HttpHeaders.wwwAuthenticateHeader,
            ignoreCase: true,
          );

          if (wwwAuthenticate != null && wwwAuthenticate.isNotEmpty) {
            return Response(
              401,
              body: payload ?? apiResponse.error,
              headers: headers,
            );
          } else {
            return Response.forbidden(
              payload ?? apiResponse.error,
              headers: headers,
            );
          }
        }
      case APIResponseStatus.REDIRECT:
        {
          var location = apiResponse.payload;
          if (location is! Uri) {
            return Response(400, body: "Invalid redirect URL: $location");
          }

          var body =
              "<html><body>Redirecting to: <a href='$location'>$location</a></body></html>";

          headers[HttpHeaders.locationHeader] = location.toString();
          headers[HttpHeaders.contentTypeHeader] = 'text/html';

          return Response(307, body: body, headers: headers);
        }
      case APIResponseStatus.BAD_REQUEST:
        return Response(
          400,
          body: payload ?? apiResponse.error,
          headers: headers,
        );
      case APIResponseStatus.CONFLICT:
        return Response(
          409,
          body: payload ?? apiResponse.error,
          headers: headers,
        );
      case APIResponseStatus.ERROR:
        {
          var error = apiResponse.error ?? '';
          var stackTrace = apiResponse.stackTrace;

          _log.severe('500 Internal Server Error', error, stackTrace);

          // The stack trace (logged above) only in development
          // ([sendsStackTraces]). Without it, an error that's a JSON value
          // (e.g. a `Map`) stays decodable by the client.
          var errorContent = stackTrace != null && sendsStackTraces
              ? '$error\n$stackTrace'
              : error;

          var retError = _resolveBodySync(errorContent, apiResponse);

          headers[HttpHeaders.contentTypeHeader] ??= 'text/plain';

          return Response.internalServerError(body: retError, headers: headers);
        }
    }
  }

  void _setTransactionsMetrics(
    APIRequest apiRequest,
    APIResponse<dynamic> apiResponse,
  ) {
    var transactions = apiRequest.transactions;
    if (transactions.isEmpty) return;

    var total = Duration.zero;

    if (transactions.length > 50) {
      transactions = transactions.toList();
      transactions.sort((t1, t2) {
        var d1 = t1.duration ?? Duration.zero;
        var d2 = t2.duration ?? Duration.zero;
        return d2.compareTo(d1);
      });
      transactions = transactions.sublist(0, 50);
    }

    for (var t in transactions) {
      var duration = t.duration;
      if (duration != null) {
        apiResponse.setMetric(
          'Transaction#${t.id}',
          duration: duration,
          description: t.info,
        );
        total = total + duration;
      }
    }

    apiResponse.setMetric(
      'All-Transactions',
      duration: total,
      n: transactions.length,
    );
  }

  @override
  String toString() {
    var domainsStr = domainsRoots.isNotEmpty
        ? ', domains: [${domainsRoots.entries.map((e) {
            var key = e.key;
            var val = e.value;

            return '${key is RegExp ? 'r/${key.pattern}/' : '`$key`'}=${val.path}';
          }).join(' ; ')}]'
        : '';

    var secureStr = securePort < 10
        ? ''
        : ', securePort: $securePort, '
              'letsEncrypt: $letsEncrypt'
              '${(letsEncrypt ? (letsEncryptProduction ? ' @production' : ' @staging') : '')}, '
              'letsEncryptDirectory: ${letsEncryptDirectory?.path}';

    return 'APIServerWorker{ apiRoot: ${apiRoot.name}[${apiRoot.version}] (${apiRoot.runtimeTypeNameUnsafe}), address: $address, port: $port$secureStr, cacheStaticFilesResponses: $cacheStaticFilesResponses, hotReload: $hotReload (${APIHotReload.get().isEnabled ? 'enabled' : 'disabled'}), cookieless: $cookieless, SESSIONID: $useSessionID, started: $isStarted, stopped: $isStopped$domainsStr }';
  }
}

extension _FileStatExtension on FileStat {
  bool get canWrite => modeString().contains('w');
}

class _APIResponseStaticFile<T> extends APIResponse<T> {
  Response fileResponse;

  _APIResponseStaticFile(this.fileResponse)
    : super(
        parseAPIResponseStatus(fileResponse.statusCode) ??
            APIResponseStatus.NOT_FOUND,
      );
}

extension _APIRequestExtension on APIRequest {
  Request toRequest() {
    var originalRequest = this.originalRequest;
    if (originalRequest is Request) {
      return originalRequest;
    }

    return Request(method.name, requestedUri);
  }
}
