import "dart:async";
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:dio_http2_adapter/dio_http2_adapter.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:logging/logging.dart';
import 'package:native_dio_adapter/native_dio_adapter.dart';
import 'package:package_info_plus/package_info_plus.dart';
import "package:photos/core/event_bus.dart";
import "package:photos/core/network/api_response.dart";
import "package:photos/core/network/endpoint_config.dart";
import 'package:photos/core/network/ente_interceptor.dart';
import "package:shared_preferences/shared_preferences.dart";
import "package:ua_client_hints/ua_client_hints.dart";

class NetworkClient {
  final _logger = Logger("NetworkClient");
  final _http2FallbackPolicy = _Http2FallbackPolicy();
  late Dio _dio;
  late Dio _downloadDio;
  late Dio _enteDio;
  final _adaptiveAdapters = <_AdaptiveHttpClientAdapter>[];
  StreamSubscription<EndpointUpdatedEvent>? _endpointUpdatedSubscription;
  static const kConnectTimeout = 15;
  static const _connectTimeout = Duration(seconds: kConnectTimeout);

  Future<void> init(
    PackageInfo packageInfo,
    SharedPreferences preferences,
  ) async {
    // Services cache these clients, so a later init (each iOS background task
    // in a surviving isolate) must keep them and only drop stale connections.
    if (_adaptiveAdapters.isNotEmpty) {
      resetHttp2Connections();
      return;
    }
    final endpointConfig = EndpointConfig(preferences);
    final String ua = await userAgent();
    final endpoint = endpointConfig.endpoint;
    _dio = Dio(_newBaseOptions(ua, packageInfo));
    _downloadDio = Dio(_newBaseOptions(ua, packageInfo));
    _enteDio = Dio(_newBaseOptions(ua, packageInfo, baseUrl: endpoint));

    _dio.httpClientAdapter = _newAdaptiveHttpClientAdapter(_connectTimeout);
    _downloadDio.httpClientAdapter = _newDownloadHttpClientAdapter(
      _connectTimeout,
    );
    _enteDio.httpClientAdapter = _newAdaptiveHttpClientAdapter(_connectTimeout);

    _setupInterceptors(endpoint);

    if (_endpointUpdatedSubscription != null) {
      await _endpointUpdatedSubscription!.cancel();
    }
    _endpointUpdatedSubscription = Bus.instance
        .on<EndpointUpdatedEvent>()
        .listen((event) {
          _enteDio.options.baseUrl = event.endpoint;
          _setupInterceptors(event.endpoint);
        });
  }

  void _setupInterceptors(String endpoint) {
    _dio.interceptors.clear();
    _dio.interceptors.add(ApiResponseInterceptor(endpoint));
    _enteDio.interceptors.clear();
    _enteDio.interceptors.add(EnteRequestInterceptor(endpoint));
    _enteDio.interceptors.add(ApiResponseInterceptor(endpoint));
  }

  BaseOptions _newBaseOptions(
    String ua,
    PackageInfo packageInfo, {
    String? baseUrl,
  }) {
    return BaseOptions(
      baseUrl: baseUrl ?? "",
      connectTimeout: _connectTimeout,
      headers: {
        HttpHeaders.userAgentHeader: ua,
        'X-Client-Version': packageInfo.version,
        'X-Client-Package': packageInfo.packageName,
      },
    );
  }

  /// Drops pooled HTTP/2 connections. Cloudflare closes idle ones while iOS
  /// suspends the app, and the pool only notices after a request fails.
  void resetHttp2Connections() {
    for (final adapter in _adaptiveAdapters) {
      adapter.resetHttp2();
    }
  }

  HttpClientAdapter _newAdaptiveHttpClientAdapter(Duration connectTimeout) {
    final fallbackAdapter = IOHttpClientAdapter();
    final fallbackPolicy = _http2FallbackPolicy;
    final adapter = _AdaptiveHttpClientAdapter(
      newHttp2Adapter: () => Http2Adapter(
        ConnectionManager(handshakeTimout: connectTimeout),
        fallbackAdapter: fallbackAdapter,
        onNotSupported: (options, requestStream, cancelFuture, exception) {
          _logHttp2UnsupportedOriginOnce(
            logger: _logger,
            fallbackPolicy: fallbackPolicy,
            uri: exception.uri,
            reason: "HTTP/2 not supported for ${options.method}",
          );
          return fallbackAdapter.fetch(options, requestStream, cancelFuture);
        },
      ),
      fallbackAdapter: fallbackAdapter,
      logger: _logger,
      fallbackPolicy: fallbackPolicy,
    );
    _adaptiveAdapters.add(adapter);
    return adapter;
  }

  HttpClientAdapter _newDownloadHttpClientAdapter(Duration connectTimeout) {
    return _HttpSchemeFallbackAdapter(
      primaryAdapter: NativeAdapter(),
      fallbackAdapter: _newAdaptiveHttpClientAdapter(connectTimeout),
    );
  }

  NetworkClient._privateConstructor();

  static NetworkClient instance = NetworkClient._privateConstructor();

  Dio getDio() => _dio;

  Dio get downloadDio => _downloadDio;

  Dio get enteDio => _enteDio;
}

class _HttpSchemeFallbackAdapter implements HttpClientAdapter {
  _HttpSchemeFallbackAdapter({
    required HttpClientAdapter primaryAdapter,
    required HttpClientAdapter fallbackAdapter,
  }) : _primaryAdapter = primaryAdapter,
       _fallbackAdapter = fallbackAdapter;

  final HttpClientAdapter _primaryAdapter;
  final HttpClientAdapter _fallbackAdapter;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    final adapter = options.uri.scheme.toLowerCase() == "http"
        ? _fallbackAdapter
        : _primaryAdapter;
    return adapter.fetch(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {
    _primaryAdapter.close(force: force);
    _fallbackAdapter.close(force: force);
  }
}

@visibleForTesting
HttpClientAdapter adaptiveHttpClientAdapterForTesting({
  required HttpClientAdapter Function() newHttp2Adapter,
  required HttpClientAdapter fallbackAdapter,
}) => _AdaptiveHttpClientAdapter(
  newHttp2Adapter: newHttp2Adapter,
  fallbackAdapter: fallbackAdapter,
  logger: Logger("NetworkClient"),
  fallbackPolicy: _Http2FallbackPolicy(),
);

class _AdaptiveHttpClientAdapter implements HttpClientAdapter {
  _AdaptiveHttpClientAdapter({
    required HttpClientAdapter Function() newHttp2Adapter,
    required HttpClientAdapter fallbackAdapter,
    required Logger logger,
    required _Http2FallbackPolicy fallbackPolicy,
  }) : _newHttp2Adapter = newHttp2Adapter,
       _http2Adapter = newHttp2Adapter(),
       _fallbackAdapter = fallbackAdapter,
       _logger = logger,
       _fallbackPolicy = fallbackPolicy;

  final HttpClientAdapter Function() _newHttp2Adapter;
  HttpClientAdapter _http2Adapter;
  final HttpClientAdapter _fallbackAdapter;
  final Logger _logger;
  final _Http2FallbackPolicy _fallbackPolicy;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.scheme != "https") {
      return _fallbackAdapter.fetch(options, requestStream, cancelFuture);
    }
    if (_fallbackPolicy.isUnsupported(options.uri)) {
      return _fallbackAdapter.fetch(options, requestStream, cancelFuture);
    }
    if (_shouldUseFallbackForRequestBody(
      options,
      requestStream,
      cancelFuture,
    )) {
      return _fallbackAdapter.fetch(options, requestStream, cancelFuture);
    }

    final http2Adapter = _http2Adapter;
    try {
      return await http2Adapter.fetch(options, requestStream, cancelFuture);
    } catch (e, s) {
      if (e is TimeoutException) {
        throw DioException.connectionTimeout(
          requestOptions: options,
          timeout: options.connectTimeout ?? Duration.zero,
          error: e,
        );
      }
      if (_isFallbackHandshakeError(e)) {
        _logHttp2UnsupportedOriginOnce(
          logger: _logger,
          fallbackPolicy: _fallbackPolicy,
          uri: options.uri,
          reason: "HTTP/2 TLS negotiation failed for ${options.method}",
        );
        return _fallbackAdapter.fetch(options, requestStream, cancelFuture);
      }
      // The peer closed the connection before processing this request, so a
      // request without a body can be sent once more on a new connection.
      if (requestStream == null && _isClosedHttp2ConnectionError(e)) {
        _logger.info(
          "HTTP/2 connection closed during ${options.method}, "
          "retrying on a new connection ($e)",
        );
        // Requests that failed on the same stale pool reset it only once.
        if (identical(_http2Adapter, http2Adapter)) {
          resetHttp2();
        }
        return _http2Adapter.fetch(options, requestStream, cancelFuture);
      }
      Error.throwWithStackTrace(e, s);
    }
  }

  void resetHttp2() {
    final stale = _http2Adapter;
    _http2Adapter = _newHttp2Adapter();
    // Lets requests still running on the old connections finish.
    stale.close();
  }

  // package:http2 does not export its exception types through Dio, so match
  // their messages: a connection closed by the peer, and a stream refused
  // with GOAWAY that "can therefore be retried (on a new connection)".
  bool _isClosedHttp2ConnectionError(Object e) {
    final message = "${e is DioException ? e.error : e}";
    return message.startsWith("HTTP/2 error: Connection error:") ||
        (message.startsWith("StreamException(") &&
            message.contains("can therefore be retried"));
  }

  @override
  void close({bool force = false}) {
    _http2Adapter.close(force: force);
    _fallbackAdapter.close(force: force);
  }

  bool _isFallbackHandshakeError(Object e) {
    if (e is HandshakeException) {
      return _isNoApplicationProtocolError(e);
    }
    if (e is DioException && e.error is HandshakeException) {
      return _isNoApplicationProtocolError(e.error! as HandshakeException);
    }
    return false;
  }

  bool _isNoApplicationProtocolError(HandshakeException e) {
    final message = "${e.message} $e".toLowerCase();
    return message.contains("no_application_protocol") ||
        message.contains("no application protocol");
  }

  // Keep body sources on Dio's IO adapter when dio_http2_adapter can close the
  // HTTP/2 outgoing stream before the body stops emitting.
  bool _shouldUseFallbackForRequestBody(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return _hasRequestBodySendTimeout(options, requestStream) ||
        _hasCancellableRequestBody(requestStream, cancelFuture) ||
        _hasSourceStreamingBody(options);
  }

  bool _hasRequestBodySendTimeout(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
  ) {
    final sendTimeout = options.sendTimeout ?? Duration.zero;
    return requestStream != null && sendTimeout > Duration.zero;
  }

  bool _hasCancellableRequestBody(
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return requestStream != null && cancelFuture != null;
  }

  bool _hasSourceStreamingBody(RequestOptions options) {
    return options.data is Stream<List<int>> || options.data is FormData;
  }
}

class _Http2FallbackPolicy {
  final _unsupportedOriginKeys = <String>{};

  bool isUnsupported(Uri uri) {
    return _unsupportedOriginKeys.contains(_originKey(uri));
  }

  bool markUnsupported(Uri uri) {
    return _unsupportedOriginKeys.add(_originKey(uri));
  }

  String originForLog(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    final port = uri.hasPort && !_isDefaultPort(scheme, uri.port)
        ? ":${uri.port}"
        : "";
    return "$scheme://${_formatHost(uri.host)}$port";
  }

  String _originKey(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    return "$scheme://${uri.host.toLowerCase()}:${_effectivePort(uri, scheme)}";
  }

  int _effectivePort(Uri uri, String scheme) {
    if (uri.hasPort) {
      return uri.port;
    }
    if (scheme == "https") {
      return 443;
    }
    if (scheme == "http") {
      return 80;
    }
    return uri.port;
  }

  bool _isDefaultPort(String scheme, int port) {
    return (scheme == "https" && port == 443) ||
        (scheme == "http" && port == 80);
  }

  String _formatHost(String host) {
    return host.contains(":") ? "[$host]" : host;
  }
}

void _logHttp2UnsupportedOriginOnce({
  required Logger logger,
  required _Http2FallbackPolicy fallbackPolicy,
  required Uri uri,
  required String reason,
}) {
  if (fallbackPolicy.markUnsupported(uri)) {
    logger.info(
      "$reason ${fallbackPolicy.originForLog(uri)}; "
      "using IO adapter for this app session",
    );
  }
}
