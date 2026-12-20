/// Turns what a user types or pastes into a server origin and, when present,
/// a Plane workspace slug.
///
/// Accepted:
/// * `https://plane.example.com`
/// * `plane.example.com` (https is assumed)
/// * `http://192.168.1.10:8088` (http must be typed explicitly)
/// * any Plane page URL, e.g. `https://plane.example.com/acme/projects/…`
///   → workspace `acme`
class ServerAddress {
  const ServerAddress({required this.origin, this.workspaceSlug});

  final Uri origin;
  final String? workspaceSlug;

  bool get isInsecure => origin.scheme == 'http';

  /// Paths at the root of a Plane instance that are not workspaces.
  static const _reservedPaths = {
    'api', 'auth', 'god-mode', 'spaces', 'static', 'live', 'uploads', 'sign-in', 'sign-up',
    'accounts', 'profile', 'invitations', 'create-workspace', 'onboarding', 'workspace-invitations',
    'installations',
  };

  /// Returns null when the input cannot be a server address.
  static ServerAddress? parse(String input) {
    var text = input.trim();
    if (text.isEmpty || text.contains(' ')) return null;
    if (!text.contains('://')) text = 'https://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    if (uri.userInfo.isNotEmpty) return null;

    final origin = Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    );
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    String? slug;
    if (segments.isNotEmpty && !_reservedPaths.contains(segments.first.toLowerCase())) {
      slug = segments.first;
    }
    return ServerAddress(origin: origin, workspaceSlug: slug);
  }

  /// True for hosts that only make sense inside a home or office network.
  bool get isPrivateNetwork {
    final host = origin.host.toLowerCase();
    if (host == 'localhost' || host.endsWith('.local') || host.endsWith('.lan') || host.endsWith('.home.arpa')) {
      return true;
    }
    if (!host.contains('.')) return true;
    final parts = host.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((p) => p == null)) return false;
    final a = parts[0]!, b = parts[1]!;
    return a == 10 || a == 127 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168) || (a == 100 && b >= 64 && b <= 127);
  }
}
