import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/feature_matching.dart';

void main() {
  test('learned matching keeps exhaustive pairing and names ALIKED', () {
    expect(matcherCommand(learnedMatchingType), 'exhaustive_matcher');
    expect(matcherCommand('sequential_matcher'), 'sequential_matcher');

    expect(
      featureExtractionArguments(
        databasePath: '/out/database.db',
        imagesPath: '/photos',
        threads: '-1',
        useGpu: true,
        learned: true,
      ),
      [
        'feature_extractor',
        '--database_path',
        '/out/database.db',
        '--image_path',
        '/photos',
        '--FeatureExtraction.use_gpu',
        '1',
        '--FeatureExtraction.num_threads',
        '-1',
        '--FeatureExtraction.type',
        alikedExtractorType,
      ],
    );
    expect(
      featureMatchingArguments(
        matchingType: learnedMatchingType,
        databasePath: '/out/database.db',
        threads: '4',
        useGpu: false,
        sequentialOverlap: '30',
      ),
      [
        'exhaustive_matcher',
        '--FeatureMatching.use_gpu',
        '0',
        '--database_path',
        '/out/database.db',
        '--FeatureMatching.num_threads',
        '4',
        '--FeatureMatching.type',
        alikedMatcherType,
      ],
    );
  });

  test('SIFT matching is unchanged, including sequential overlap', () {
    expect(
      featureExtractionArguments(
        databasePath: '/db',
        imagesPath: '/photos',
        threads: '2',
        useGpu: false,
        learned: false,
      ),
      isNot(contains(alikedExtractorType)),
    );
    expect(
      featureMatchingArguments(
        matchingType: 'sequential_matcher',
        databasePath: '/db',
        threads: '2',
        useGpu: true,
        sequentialOverlap: '12',
      ),
      [
        'sequential_matcher',
        '--FeatureMatching.use_gpu',
        '1',
        '--database_path',
        '/db',
        '--FeatureMatching.num_threads',
        '2',
        '--SequentialMatching.overlap',
        '12',
      ],
    );
  });

  test('one shared camera is an image-reader flag', () {
    expect(
      featureExtractionArguments(
        databasePath: '/db',
        imagesPath: '/photos',
        threads: '2',
        useGpu: false,
        learned: false,
        singleCamera: true,
      ),
      [
        'feature_extractor',
        '--database_path',
        '/db',
        '--image_path',
        '/photos',
        '--FeatureExtraction.use_gpu',
        '0',
        '--FeatureExtraction.num_threads',
        '2',
        '--ImageReader.single_camera',
        '1',
      ],
    );
    expect(
      featureExtractionArguments(
        databasePath: '/db',
        imagesPath: '/photos',
        threads: '2',
        useGpu: false,
        learned: false,
        singleCamera: true,
        maskPath: '/masks',
      ),
      [
        'feature_extractor',
        '--database_path',
        '/db',
        '--image_path',
        '/photos',
        '--FeatureExtraction.use_gpu',
        '0',
        '--FeatureExtraction.num_threads',
        '2',
        '--ImageReader.single_camera',
        '1',
        '--ImageReader.mask_path',
        '/masks',
      ],
    );
  });

  test('a turntable mapper keeps the first bundle adjustment', () {
    expect(
      globalMapperArguments(
        databasePath: '/db',
        imagesPath: '/photos',
        outputPath: '/sparse',
      ),
      [
        'global_mapper',
        '--database_path',
        '/db',
        '--image_path',
        '/photos',
        '--output_path',
        '/sparse',
      ],
    );
    expect(
      globalMapperArguments(
        databasePath: '/db',
        imagesPath: '/photos',
        outputPath: '/sparse',
        turntable: true,
      ),
      contains('--GlobalMapper.skip_retriangulation'),
    );
  });

  test('learned models leave the GPU off on macOS', () {
    expect(
      featureGpuEnabled(learned: true, macOS: true, useGpu: true),
      isFalse,
    );
    expect(
      featureGpuEnabled(learned: true, macOS: false, useGpu: true),
      isTrue,
    );
    expect(
      featureGpuEnabled(learned: false, macOS: true, useGpu: true),
      isTrue,
    );
  });

  test('the first run is the one whose model files are missing', () {
    final cache = path.join('/home/user', '.cache', 'colmap');
    expect(
      learnedModelCacheDirectory({'HOME': '/home/user'}, windows: false),
      cache,
    );
    expect(
      learnedModelCacheDirectory({
        'USERPROFILE': r'C:\Users\ada',
        'HOME': '/ignored',
      }, windows: true),
      path.join(r'C:\Users\ada', '.cache', 'colmap'),
    );
    expect(learnedModelCacheDirectory(const {}, windows: false), '');

    final present = {path.join(cache, alikedExtractorModelFile)};
    expect(
      learnedModelReady(cache, alikedExtractorModelFile, present.contains),
      isTrue,
    );
    expect(
      learnedModelReady(cache, alikedMatcherModelFile, present.contains),
      isFalse,
    );
    expect(
      learnedModelReady('', alikedExtractorModelFile, present.contains),
      isFalse,
    );
    expect(
      extractionStepLabel(learned: true, downloading: true),
      'Downloading feature models',
    );
    expect(
      extractionStepLabel(learned: true, downloading: false),
      'Feature extraction',
    );
    expect(
      matchingStepLabel(learned: false, downloading: true),
      'SiftMatching',
    );
  });

  test('a download failure is recognised and a normal line is not', () {
    expect(
      learnedDownloadFailed('Check failed: Failed to download file'),
      isTrue,
    );
    expect(
      learnedDownloadFailed(
        'The downloaded file does not match the expected SHA256',
      ),
      isTrue,
    );
    expect(learnedDownloadFailed('Processed file [1/11]'), isFalse);
  });
}
