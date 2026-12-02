import 'package:flutter_test/flutter_test.dart';
import 'package:simple_photogrammetry_gui/utils/hardware_info.dart';

// Excerpt of `system_profiler SPDisplaysDataType` on an M4 Max MacBook Pro.
const m4Max = '''
Graphics/Displays:

    Apple M4 Max:

      Chipset Model: Apple M4 Max
      Type: GPU
      Bus: Built-In
      Total Number of Cores: 32
      Vendor: Apple (0x106b)
      Metal Support: Metal 3
''';

void main() {
  test('macGpuName reads the chipset and Metal version', () {
    expect(macGpuName(m4Max), 'Apple M4 Max (Metal 3)');
  });

  test('macGpuName without a Metal line keeps the chipset', () {
    expect(macGpuName('      Chipset Model: Intel UHD Graphics 630\n'), 'Intel UHD Graphics 630');
  });

  test('macGpuName returns null when no GPU is listed', () {
    expect(macGpuName('Graphics/Displays:\n'), isNull);
  });
}
