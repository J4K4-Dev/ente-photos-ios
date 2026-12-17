import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:http2/transport.dart';
import 'package:photos/core/network/network.dart';

void main() {
  test(
    'a closed HTTP/2 connection retries over HTTP/1.1 and stays there',
    () async {
      final http2 = _Adapter(
        (_) => throw TransportConnectionException(
          ErrorCode.CONNECT_ERROR,
          'Connection is being forcefully terminated.',
        ),
      );
      final http1 = _Adapter((_) => ResponseBody.fromString('ok', 200));
      final adapter = adaptiveHttpClientAdapter(http2, http1);
      final get = RequestOptions(
        path: 'https://example.com/collections/v2/diff',
      );

      expect((await adapter.fetch(get, null, null)).statusCode, 200);
      expect(await adapter.fetch(get, null, null), isNotNull);
      expect(http2.calls, 1);
      expect(http1.calls, 2);
    },
  );

  test('a request with a body is not sent twice', () async {
    final http2 = _Adapter(
      (_) => throw TransportConnectionException(
        ErrorCode.CONNECT_ERROR,
        'Connection is being forcefully terminated.',
      ),
    );
    final http1 = _Adapter((_) => ResponseBody.fromString('ok', 200));
    final adapter = adaptiveHttpClientAdapter(http2, http1);
    await expectLater(
      adapter.fetch(
        RequestOptions(path: 'https://example.com/files', method: 'POST'),
        Stream.value(Uint8List(1)),
        null,
      ),
      throwsA(isA<TransportConnectionException>()),
    );
    expect(http1.calls, 0);
  });
}

HttpClientAdapter adaptiveHttpClientAdapter(
  HttpClientAdapter http2,
  HttpClientAdapter http1,
) => adaptiveHttpClientAdapterForTesting(
  http2Adapter: http2,
  fallbackAdapter: http1,
);

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final ResponseBody Function(RequestOptions) respond;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}
