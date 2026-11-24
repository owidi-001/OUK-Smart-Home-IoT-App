/// Operating mode owned and confirmed by the ESP32.
enum SystemMode {
  /// ESP32 decides fan/heater from temperature thresholds.
  auto,

  /// User drives fan/heater; ESP32 still enforces safety rules.
  manual;

  /// Wire representation shared with the firmware.
  String get wire => this == SystemMode.auto ? 'AUTO' : 'MANUAL';

  static SystemMode? tryParse(Object? raw) {
    if (raw is! String) return null;
    switch (raw.trim().toUpperCase()) {
      case 'AUTO':
        return SystemMode.auto;
      case 'MANUAL':
        return SystemMode.manual;
    }
    return null;
  }
}
