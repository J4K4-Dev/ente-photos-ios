import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:http2/transport.dart';
import 'package:photos/core/network/network.dart';

void main() {
  final closed = TransportConnectionException(
    ErrorCode.CONNECT_ERROR,
    'Connection is being forcefully terminated.',
  );

  test('a closed HTTP/2 connection retries once on a new one', () async {
    final pools = <_Adapter>[
      _Adapter((_) => throw closed),
      _Adapter((_) => ResponseBody.fromString('ok', 200)),
    ];
    var created = 0;
    final http1 = _Adapter((_) => ResponseBody.fromString('ok', 200));
    final adapter = adaptiveHttpClientAdapterForTesting(
      newHttp2Adapter: () => pools[created++],
      fallbackAdapter: http1,
    );
    final get = RequestOptions(path: 'https://example.com/collections/v2/diff');

    expect((await adapter.fetch(get, null, null)).statusCode, 200);
    await adapter.fetch(get, null, null);
    expect(pools[0].closed, isTrue);
    expect([pools[0].calls, pools[1].calls, http1.calls], [1, 2, 0]);
  });

  test('a request with a body is not sent twice', () async {
    final http2 = _Adapter((_) => throw closed);
    var created = 0;
    final adapter = adaptiveHttpClientAdapterForTesting(
      newHttp2Adapter: () {
        created++;
        return http2;
      },
      fallbackAdapter: _Adapter((_) => ResponseBody.fromString('ok', 200)),
    );
    await expectLater(
      adapter.fetch(
        RequestOptions(path: 'https://example.com/files', method: 'POST'),
        Stream.value(Uint8List(1)),
        null,
      ),
      throwsA(isA<TransportConnectionException>()),
    );
    expect([http2.calls, created], [1, 1]);
  });
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final ResponseBody Function(RequestOptions) respond;
  int calls = 0;
  bool closed = false;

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
  void close({bool force = false}) => closed = true;
}
