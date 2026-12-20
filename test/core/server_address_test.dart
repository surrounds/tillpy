import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/core/network/server_address.dart';

void main() {
  test('bare host gets https', () {
    final a = ServerAddress.parse('plane.example.com')!;
    expect(a.origin.toString(), 'https://plane.example.com');
    expect(a.workspaceSlug, isNull);
    expect(a.isInsecure, isFalse);
  });

  test('explicit http with port is kept', () {
    final a = ServerAddress.parse(' http://192.168.50.58:8088/ ')!;
    expect(a.origin.toString(), 'http://192.168.50.58:8088');
    expect(a.isInsecure, isTrue);
    expect(a.isPrivateNetwork, isTrue);
  });

  test('workspace slug comes from a pasted page link', () {
    final a = ServerAddress.parse('https://plane.example.com/acme/projects/123/issues/?x=1#top')!;
    expect(a.origin.toString(), 'https://plane.example.com');
    expect(a.workspaceSlug, 'acme');
  });

  test('reserved root paths are not workspaces', () {
    expect(ServerAddress.parse('https://plane.example.com/god-mode/')!.workspaceSlug, isNull);
    expect(ServerAddress.parse('https://plane.example.com/api/v1/')!.workspaceSlug, isNull);
    expect(ServerAddress.parse('https://plane.example.com/sign-in')!.workspaceSlug, isNull);
  });

  test('rejects garbage, other schemes and embedded credentials', () {
    expect(ServerAddress.parse(''), isNull);
    expect(ServerAddress.parse('not a url'), isNull);
    expect(ServerAddress.parse('ftp://plane.example.com'), isNull);
    expect(ServerAddress.parse('https://user:pass@plane.example.com'), isNull);
  });

  test('private network detection', () {
    bool private(String s) => ServerAddress.parse(s)!.isPrivateNetwork;
    expect(private('http://10.0.0.5'), isTrue);
    expect(private('http://172.20.1.1'), isTrue);
    expect(private('http://172.32.1.1'), isFalse);
    expect(private('http://nas.local:8088'), isTrue);
    expect(private('http://plane'), isTrue);
    expect(private('http://100.100.1.1'), isTrue); // Tailscale CGNAT range
    expect(private('https://plane.example.com'), isFalse);
  });
}
