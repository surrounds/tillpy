import '../../domain/adapters/provider_adapter.dart';

/// User-facing explanation of a provider error.
String describeProviderError(ProviderErrorKind kind, {bool insecure = false, bool privateNetwork = false}) {
  switch (kind) {
    case ProviderErrorKind.network:
      return privateNetwork
          ? 'Could not reach the server. Check that this device is on the same network, '
              'and that Local Network access is allowed for this app in Settings.'
          : 'Could not reach the server. Check the address and your internet connection.';
    case ProviderErrorKind.insecureTransport:
      return 'The system blocked a plain http connection. Use https, or allow http for this connection.';
    case ProviderErrorKind.certificate:
      return 'The server certificate is not trusted. Self-signed certificates are not supported yet.';
    case ProviderErrorKind.notThisProvider:
      return insecure
          ? 'Something answered at this address, but it does not look like Plane. Check the port.'
          : 'Something answered at this address, but it does not look like Plane.';
    case ProviderErrorKind.unauthorized:
      return 'The API token was rejected. Create a new one in Plane: Profile settings → Personal access tokens.';
    case ProviderErrorKind.forbidden:
      return 'The token works, but it cannot open this workspace. Check the workspace slug.';
    case ProviderErrorKind.notFound:
      return 'Not found on this server. Check the address and the workspace slug.';
    case ProviderErrorKind.rateLimited:
      return 'The server asked to slow down. The app will retry shortly.';
    case ProviderErrorKind.server:
      return 'The server had an error. Try again later.';
    case ProviderErrorKind.unexpected:
      return 'Unexpected response from the server.';
  }
}

ProviderErrorKind? providerErrorKindFromName(String? name) {
  if (name == null) return null;
  for (final k in ProviderErrorKind.values) {
    if (k.name == name) return k;
  }
  return ProviderErrorKind.unexpected;
}
