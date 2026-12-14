String? catalogSource(String id, {bool full = false}) {
  if (id.startsWith('javbus:movie:') || id.startsWith('javbus:actress:')) {
    return full ? 'JavBus' : 'Bus';
  }
  if (id.startsWith('javdb:movie:') || id.startsWith('javdb:actress:')) {
    return full ? 'JavDB' : 'DB';
  }
  return null;
}
