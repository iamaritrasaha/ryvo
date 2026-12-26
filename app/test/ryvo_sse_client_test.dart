import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ryvo/data/ryvo_sse_client.dart';

void main() {
  group('SseParser', () {
    test('parses ping and state events across split CRLF chunks', () {
      final parser = SseParser();
      expect(parser.addChunk(': keepalive\r'), isEmpty);
      expect(parser.addChunk('\nevent: ping\r\n'), isEmpty);
      final first = parser.addChunk('data: {"title":"Ryvo Room 1","uptime":60}\r\n\r\n');
      expect(first, hasLength(1));
      expect(first.single.event, 'ping');
      expect(first.single.data, '{"title":"Ryvo Room 1","uptime":60}');

      final second = parser.addChunk(
        'event: state\ndata: {"name_id":"switch/Relay 1",\ndata: "value":true}\n\n',
      );
      expect(second, hasLength(1));
      expect(second.single.event, 'state');
      expect(second.single.data, '{"name_id":"switch/Relay 1",\n"value":true}');
    });
  });

  group('HttpRyvoSseClient', () {
    test('streams authenticated SSE events and stops cleanly on 401', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final validAuth = 'Basic ${base64Encode(utf8.encode('ryvo:pw'))}';

      server.listen((req) async {
        if (req.headers.value(HttpHeaders.authorizationHeader) != validAuth) {
          req.response.statusCode = 401;
          await req.response.close();
          return;
        }
        req.response.statusCode = 200;
        req.response.headers.contentType =
            ContentType('text', 'event-stream', charset: 'utf-8');
        req.response.bufferOutput = false;
        req.response.write(
          'event: ping\ndata: {"title":"Ryvo Room 1","uptime":120}\n\n',
        );
        req.response.write(
          'event: state\ndata: {"name_id":"switch/Relay 1","value":true}\n\n',
        );
        await req.response.flush();
      });

      final client = HttpRyvoSseClient();
      addTearDown(client.dispose);

      final received = <SseEvent>[];
      final sub = client.events.listen(received.add);
      addTearDown(sub.cancel);

      client.connect(
        baseUrl: 'http://127.0.0.1:${server.port}',
        username: 'ryvo',
        password: 'pw',
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(received.length, greaterThanOrEqualTo(2));
      expect(received[0].event, 'ping');
      expect(received[1].event, 'state');

      client.disconnect();

      final unauth = Completer<void>();
      final uSub = client.onUnauthorized.listen((_) {
        if (!unauth.isCompleted) unauth.complete();
      });
      addTearDown(uSub.cancel);

      client.connect(
        baseUrl: 'http://127.0.0.1:${server.port}',
        username: 'ryvo',
        password: 'wrong',
      );
      await unauth.future.timeout(const Duration(seconds: 2));
    });
  });
}
