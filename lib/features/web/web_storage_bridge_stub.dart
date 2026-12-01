/// In-memory storage driver used in non-browser VM tests.
class PlatformWebStorage {
  final Map<String, String> _data = <String, String>{};

  String? getItem(String key) => _data[key];

  void setItem(String key, String value) {
    _data[key] = value;
  }

  void downloadJson(String fileName, String jsonContent) {
    // No-op in headless VM tests; verified via DataExportPort tests.
  }
}
