import 'package:jnext/features/javdb/javdb_device_auth.dart';

class FixtureJavdbDeviceStore implements JavdbDeviceStore {
  FixtureJavdbDeviceStore({bool empty = false})
    : value = empty
          ? null
          : JavdbDeviceAuth(
              id: 'fixture-device-00000001',
              secret: List.filled(64, '0').join(),
              clockOffsetSeconds: 0,
            );
  JavdbDeviceAuth? value;
  int reads = 0, writes = 0, clears = 0;
  @override
  Future<JavdbDeviceAuth?> read(String host) async {
    reads++;
    return value;
  }

  @override
  Future<void> write(String host, JavdbDeviceAuth value) async {
    writes++;
    this.value = value;
  }

  @override
  Future<void> clear(String host) async {
    clears++;
    value = null;
  }
}

Future<Map<String, String>> fixtureAuthDeviceInfo() async => {
  'device_name': 'Fixture client',
  'device_model': 'Fixture model',
  'system_version': 'Fixture system',
};
