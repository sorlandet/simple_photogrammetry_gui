import 'package:path/path.dart' as path;

/// Saved value of [feature_matching_type] that uses ALIKED and LightGlue.
const learnedMatchingType = "learned";

const alikedExtractorType = "ALIKED_N16ROT";
const alikedMatcherType = "ALIKED_LIGHTGLUE";

/// File names COLMAP 4.2.1 caches for the default model URIs, under
/// `<home>/.cache/colmap`. The hash is the checksum pinned in that build.
const alikedExtractorModelFile =
    "39c423d0a6f03d39ec89d3d1d61853765c2fb6a8b8381376c703e5758778a547-aliked-n16rot.onnx";
const alikedMatcherModelFile =
    "b9a5de7204648b18a8cf5dcac819f9d30de1a5961ef03756803c8b86c2dceb8d-aliked-lightglue.onnx";

const learnedModelDownloadFailure =
    "the feature models could not be downloaded";

bool isLearnedMatching(String type) => type == learnedMatchingType;

/// COLMAP command that pairs the photos. Learned matching still compares
/// every photo with every other one; only the features change.
String matcherCommand(String type) =>
    isLearnedMatching(type) ? "exhaustive_matcher" : type;

/// Learned models on macOS run on the CPU. The Homebrew build has no GPU
/// backend for them, and asking for one makes the step fail.
bool featureGpuEnabled({
  required bool learned,
  required bool macOS,
  required bool useGpu,
}) => learned && macOS ? false : useGpu;

String extractionStepLabel({required bool learned, required bool downloading}) {
  if (!learned) return "Sift Extraction";
  return downloading ? "Downloading feature models" : "Feature extraction";
}

String matchingStepLabel({required bool learned, required bool downloading}) {
  if (!learned) return "SiftMatching";
  return downloading ? "Downloading feature models" : "Feature matching";
}

/// Where COLMAP stores a downloaded model. Empty when the home directory
/// is not known, which the caller treats as "not downloaded yet".
String learnedModelCacheDirectory(
  Map<String, String> environment, {
  required bool windows,
}) {
  final home = windows
      ? (environment["USERPROFILE"] ?? environment["HOME"])
      : environment["HOME"];
  if (home == null || home.isEmpty) return "";
  return path.join(home, ".cache", "colmap");
}

bool learnedModelReady(
  String cacheDirectory,
  String fileName,
  bool Function(String path) exists,
) {
  if (cacheDirectory.isEmpty) return false;
  return exists(path.join(cacheDirectory, fileName));
}

/// A line from COLMAP while a pinned model could not be fetched or checked.
bool learnedDownloadFailed(String line) {
  final text = line.toLowerCase();
  return text.contains("failed to download") ||
      text.contains("does not match the expected sha256");
}

List<String> featureExtractionArguments({
  required String databasePath,
  required String imagesPath,
  required String threads,
  required bool useGpu,
  required bool learned,
  bool singleCamera = false,
  String? maskPath,
}) => [
  "feature_extractor",
  "--database_path",
  databasePath,
  "--image_path",
  imagesPath,
  "--FeatureExtraction.use_gpu",
  useGpu ? "1" : "0",
  "--FeatureExtraction.num_threads",
  threads,
  if (learned) ...["--FeatureExtraction.type", alikedExtractorType],
  if (singleCamera) ...["--ImageReader.single_camera", "1"],
  if (maskPath != null) ...["--ImageReader.mask_path", maskPath],
];

/// A turntable's retriangulation pass deletes the points the first bundle
/// adjustment kept. Skipping it leaves that model in place.
List<String> globalMapperArguments({
  required String databasePath,
  required String imagesPath,
  required String outputPath,
  bool turntable = false,
}) => [
  "global_mapper",
  "--database_path",
  databasePath,
  "--image_path",
  imagesPath,
  "--output_path",
  outputPath,
  if (turntable) ...["--GlobalMapper.skip_retriangulation", "1"],
];

List<String> featureMatchingArguments({
  required String matchingType,
  required String databasePath,
  required String threads,
  required bool useGpu,
  required String sequentialOverlap,
}) => [
  matcherCommand(matchingType),
  "--FeatureMatching.use_gpu",
  useGpu ? "1" : "0",
  "--database_path",
  databasePath,
  "--FeatureMatching.num_threads",
  threads,
  if (isLearnedMatching(matchingType)) ...[
    "--FeatureMatching.type",
    alikedMatcherType,
  ],
  if (matchingType == "sequential_matcher") ...[
    "--SequentialMatching.overlap",
    sequentialOverlap,
  ],
];
