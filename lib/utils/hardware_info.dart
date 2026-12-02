import 'dart:io';

/// One line about the hardware the pipeline will use, shown under the
/// Photogrammetry / Gaussian Splatting switch.
Future<String> describeHardware(String gpuType) async {
  if (Platform.isMacOS) {
    String? gpu;
    try {
      final result = await Process.run('system_profiler', ['SPDisplaysDataType']);
      gpu = macGpuName(result.stdout.toString());
    } catch (_) {}
    return gpu == null
        ? "No GPU found - Gaussian splats and dense point clouds need Metal"
        : "GPU: $gpu - used for Gaussian splats and dense point clouds; COLMAP runs on the CPU";
  }
  switch (gpuType) {
    case 'cuda':
      return "GPU: NVIDIA (CUDA)";
    case 'amd':
      return "GPU: AMD (HIP, beta)";
    default:
      return "CPU only - Gaussian splatting is unavailable";
  }
}

/// "Apple M4 Max (Metal 3)", from `system_profiler SPDisplaysDataType`.
String? macGpuName(String systemProfilerOutput) {
  final chipset = RegExp(r'Chipset Model:\s*(.+)').firstMatch(systemProfilerOutput)?[1]?.trim();
  if (chipset == null) return null;
  final metal = RegExp(r'Metal Support:\s*(.+)').firstMatch(systemProfilerOutput)?[1]?.trim();
  return metal == null ? chipset : "$chipset ($metal)";
}
