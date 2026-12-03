import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as raster;
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_photogrammetry_gui/main.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
import 'package:simple_photogrammetry_gui/scanningScreen/scanningScreenModel.dart';
import 'package:simple_photogrammetry_gui/utils/dense_progress.dart';
import 'package:simple_photogrammetry_gui/utils/feature_matching.dart';
import 'package:simple_photogrammetry_gui/utils/job_log.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';
import 'package:simple_photogrammetry_gui/utils/scene_viewer.dart';

// Shell scripts standing in for the helper programs. Each one logs its call to
// calls.log and writes the files the next step reads. A file named
// fail-<program or COLMAP command> next to them makes that program exit with
// code 1; a file named no-model makes global_mapper place no cameras.
// OpenMVS and Brush live one folder below the others, so $bin is found by
// looking for calls.log.
const _prelude = r'''#!/bin/sh
bin=$(cd "$(dirname "$0")/.." && pwd)
[ -e "$bin/calls.log" ] || bin=$(cd "$(dirname "$0")" && pwd)
''';

const _fakeTools = {
  'colmap': r'''
cmd=$1; shift
echo "colmap $cmd" >> "$bin/calls.log"
[ -e "$bin/fail-$cmd" ] && exit 1
[ "$cmd" = feature_extractor ] && [ -e "$bin/download-fail" ] && echo "Failed to download file" && exit 1
out=""
input=""
while [ $# -gt 0 ]; do
  [ "$1" = "--output_path" ] && out=$2
  [ "$1" = "--image_path" ] && input=$2
  shift
done
case "$cmd" in
  global_mapper)
    [ -e "$bin/no-model" ] || {
      mkdir -p "$out/0"
      if [ -e "$bin/poor-alignment" ]; then reg=0; pts=8
      elif [ -e "$bin/limited-alignment" ]; then reg=1; pts=500
      else reg=1; pts=2000
      fi
      python3 -c 'import struct,sys; open(sys.argv[1],"wb").write(struct.pack("<Q", int(sys.argv[2])))' "$out/0/images.bin" "$reg"
      python3 -c 'import struct,sys; open(sys.argv[1],"wb").write(struct.pack("<Q", int(sys.argv[2])))' "$out/0/points3D.bin" "$pts"
    }
    ;;
  image_undistorter)
    mkdir -p "$out/sparse" "$out/images"
    for photo in "$input"/*.jpg; do [ -f "$photo" ] && cp "$photo" "$out/images/"; done
    : > "$out/sparse/images.bin"
    ;;
  model_converter) case "$out" in *.nvm) : > "$out" ;; *) : > "$out/images.txt" ;; esac ;;
esac
''',
  // Like the real program, succeeds on an empty folder.
  'fast_downscaler': r'''
echo "fast_downscaler" >> "$bin/calls.log"
for photo in "$1"/*; do [ -f "$photo" ] && cp "$photo" "$2"/; done
exit 0
''',
  'OpenMVS/InterfaceCOLMAP': r'''
echo "InterfaceCOLMAP" >> "$bin/calls.log"
while [ $# -gt 0 ]; do [ "$1" = "--output-file" ] && : > "$2"; shift; done
''',
  'OpenMVS/DensifyPointCloud': r'''
echo "DensifyPointCloud" >> "$bin/calls.log"
[ -e "$bin/fail-DensifyPointCloud" ] && exit 1
echo "Selecting images for dense reconstruction completed: 3 images (5ms)"
echo "Depth-map for image  2 estimated via Metal: 10x10 (1ms)"
echo "Depth-map for image  0 estimated via Metal: 10x10 (1ms)"
echo "Depth-map for image  1 estimated via Metal: 10x10 (1ms)"
while [ $# -gt 0 ]; do
  if [ "$1" = "--output-file" ]; then
    : > "$2"
    if [ ! -e "$bin/no-dense-points" ]; then
      printf 'dense cloud' > "$(dirname "$2")/model_dense.ply"
    fi
  fi
  shift
done
''',
  'OpenMVS/ReconstructMesh': r'''
echo "ReconstructMesh" >> "$bin/calls.log"
while [ $# -gt 0 ]; do
  if [ "$1" = "--working-folder" ]; then
    printf 'mesh' > "$2/model_surface.ply"
    exit 0
  fi
  shift
done
exit 1
''',
  'PoissonRecon': r'''
echo "PoissonRecon" >> "$bin/calls.log"
while [ $# -gt 0 ]; do [ "$1" = "--out" ] && : > "$2"; shift; done
''',
  'SurfaceTrimmer': r'''
echo "SurfaceTrimmer" >> "$bin/calls.log"
while [ $# -gt 0 ]; do [ "$1" = "--out" ] && : > "$2"; shift; done
''',
  'decimateMesh': r'''
echo "decimateMesh" >> "$bin/calls.log"
while [ $# -gt 0 ]; do [ "$1" = "-o" ] && : > "$2/model_surface_decimated.ply"; shift; done
''',
  'texrecon': r'''
echo "texrecon" >> "$bin/calls.log"
[ -e "$bin/fail-texrecon" ] && exit 1
for last in "$@"; do :; done
: > "$last.obj"
''',
  'brush/brush_app': r'''
echo "brush $*" >> "$bin/calls.log"
echo "160/300 Steps (8.0/s, 17s remaining)"
echo "160/300 Steps (8.0/s, 17s remaining)"
echo "Loading dataset with 11 training, 0 eval views"
echo "Loading dataset with 11 training, 0 eval views"
mkdir -p target/autotune
out=""; steps=""
while [ $# -gt 0 ]; do
  [ "$1" = "--export-path" ] && out=$2
  [ "$1" = "--export-every" ] && steps=$2
  shift
done
: > "$out/export_$steps.ply"
''',
};

class _FakeView {
  bool stop = false;
  bool useGpu = false;
  String status = '';
  String logs = '';
  String alignmentNote = '';
  bool alignmentLimited = false;
  Object? splatProgress;
  int? splatCount;
  DenseProgress? denseProgress;
  List<String> stepTimes = [];
  int denseDone = 0;
  int denseTotal = 0;
  void setState(void Function() update) {
    update();
    final progress = denseProgress;
    if (progress != null && progress.done >= denseDone) {
      denseDone = progress.done;
      denseTotal = progress.total;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory bin;
  late Directory cache;
  late Directory images;
  late Directory output;
  late String savedMatching;
  late String savedOverlap;
  late String savedMeshing;
  late String savedSplatSteps;

  List<String> calls() =>
      File(path.join(bin.path, 'calls.log')).readAsLinesSync();

  String jobLog() =>
      File(path.join(output.path, jobLogFileName)).readAsStringSync();

  Future<void> writeOutput(String relative, String contents) async {
    final file = File(path.join(output.path, relative));
    await file.create(recursive: true);
    await file.writeAsString(contents);
  }

  Future<void> writePhotoMask({
    String relative = 'temp/image_masks/photo.jpg.png',
    bool foreground = true,
  }) async {
    final file = File(path.join(output.path, relative));
    await file.create(recursive: true);
    final mask = raster.Image(width: 2, height: 1, numChannels: 1);
    if (foreground) mask.getPixel(1, 0).r = 255;
    await file.writeAsBytes(raster.encodePng(mask));
  }

  Future<_FakeView> run({
    bool splat = false,
    String? modelCache,
    bool useGpu = false,
    bool resume = false,
  }) async {
    final view = _FakeView()..useGpu = useGpu;
    // Low quality, so the photos go through fast_downscaler.
    await ScanningScreenModel(
      executableDirectory: bin.path,
      modelCacheDirectory: modelCache,
    ).scanningProcess(view, images.path, output.path, 2, splat, resume: resume);
    return view;
  }

  void saveJob({String? completed, String? failed, bool turntable = false}) {
    writeJobFileSync(
      File(path.join(output.path, jobFileName)),
      JobRecord(
        images: images.path,
        splat: false,
        quality: 2,
        matching: feature_matching_type,
        overlap: sequential_matcher_overlap,
        meshing: meshing_type,
        splatSteps: splat_training_steps,
        turntable: turntable,
        completed: completed,
        failed: failed,
      ),
    );
  }

  setUp(() async {
    savedMatching = feature_matching_type;
    savedOverlap = sequential_matcher_overlap;
    savedMeshing = meshing_type;
    savedSplatSteps = splat_training_steps;
    root = await Directory.systemTemp.createTemp('spg-steps-');
    bin = await Directory(path.join(root.path, 'bin')).create();
    cache = await Directory(path.join(root.path, 'cache')).create();
    images = await Directory(path.join(root.path, 'images')).create();
    output = await Directory(path.join(root.path, 'output')).create();
    await File(
      path.join(images.path, 'photo.jpg'),
    ).writeAsString('not really a photo');
    await File(path.join(bin.path, 'calls.log')).create();

    for (final MapEntry(key: program, value: body) in _fakeTools.entries) {
      final file = File(path.join(bin.path, program));
      await file.parent.create(recursive: true);
      await file.writeAsString(_prelude + body);
      final chmod = await Process.run('chmod', ['+x', file.path]);
      expect(chmod.exitCode, 0, reason: chmod.stderr.toString());
    }

    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => call.method == 'getApplicationCacheDirectory'
              ? cache.path
              : root.path,
        );
  });

  tearDown(() async {
    feature_matching_type = savedMatching;
    sequential_matcher_overlap = savedOverlap;
    meshing_type = savedMeshing;
    splat_training_steps = savedSplatSteps;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await root.delete(recursive: true);
  });

  group('pipeline steps', () {
    test('a photogrammetry job runs every step across two runs', () async {
      final view = await run();

      expect(view.status, 'Mesh ready', reason: view.logs);
      expect(view.stepTimes.join('\n'), contains('Densifying Point Cloud'));
      expect(view.denseDone, 3);
      expect(view.denseTotal, 3);
      expect(view.alignmentNote, '1 of 1 photos aligned, 2,000 points');
      expect(view.logs, contains('1 of 1 photos aligned, 2,000 points'));
      final log = jobLog();
      expect(log, contains('job started'));
      expect(log, matches(RegExp(r'\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}')));
      expect(log, contains(path.join(bin.path, 'colmap')));
      expect(
        log,
        contains(
          'feature_extractor --database_path ${path.join(output.path, 'temp', 'database.db')}',
        ),
      );
      expect(log, contains('1 of 1 photos aligned, 2,000 points'));
      final textured = await run(resume: true);
      expect(textured.status, startsWith('Done · '), reason: textured.logs);
      expect(resumableJobAt(output.path), isNull);
      expect(calls(), [
        'fast_downscaler',
        'colmap feature_extractor',
        'colmap exhaustive_matcher',
        'colmap view_graph_calibrator',
        'colmap global_mapper',
        'colmap image_undistorter',
        'colmap model_converter',
        'colmap model_converter',
        'InterfaceCOLMAP',
        'DensifyPointCloud',
        'PoissonRecon',
        'SurfaceTrimmer',
        'decimateMesh',
        'texrecon',
      ]);
    });

    test('a program that fails stops the job at its step', () async {
      await File(path.join(bin.path, 'fail-feature_extractor')).create();

      final view = await run();

      expect(
        view.status,
        'Failed at feature extraction: COLMAP feature_extractor exited with code 1',
      );
      expect(calls(), isNot(contains('colmap exhaustive_matcher')));
      final log = jobLog();
      expect(log, contains('feature_extractor'));
      expect(log, contains('exited with code 1'));
      expect(log, isNot(contains('exhaustive_matcher')));
    });

    test('alignment without a model stops before dense reconstruction', () async {
      await File(path.join(bin.path, 'no-model')).create();

      final view = await run();

      expect(
        view.status,
        'Failed at camera alignment: COLMAP could not align the photos, so no camera model was built',
      );
      expect(calls(), isNot(contains('colmap image_undistorter')));
      expect(calls(), isNot(contains('DensifyPointCloud')));
    });

    // What COLMAP 4.2.1 does with photos it cannot align: "Global mapping
    // failed", exit code 1.
    test(
      'a poor alignment stops before dense reconstruction and says how to reshoot',
      () async {
        await File(path.join(bin.path, 'poor-alignment')).create();

        final view = await run();

        expect(
          view.status,
          startsWith(
            'Failed at camera alignment: 0 of 1 photos aligned, 8 points.',
          ),
        );
        expect(view.status, contains('Reshoot with more overlap'));
        expect(view.alignmentNote, isEmpty);
        expect(calls(), isNot(contains('colmap image_undistorter')));
        expect(calls(), isNot(contains('DensifyPointCloud')));
      },
    );

    test(
      'the mesh is available before starting texturing separately',
      () async {
        final view = await run();

        expect(view.status, 'Mesh ready');
        expect(calls(), isNot(contains('texrecon')));
        expect(
          sceneMeshRelative(output.path),
          'temp/model_surface_decimated.ply',
        );
        final checkpoint = resumableJobAt(output.path)!;
        expect(checkpoint.completed, jobDecimate);
        expect(nextJobStep(output.path, checkpoint), jobTexture);

        await File(path.join(bin.path, 'calls.log')).writeAsString('');
        final textured = await run(resume: true);

        expect(textured.status, startsWith('Done · '), reason: textured.logs);
        expect(calls(), ['texrecon']);
      },
    );

    test('an OpenMVS PLY is ready to preview and texture', () async {
      meshing_type = 'openmvs';

      final view = await run();

      expect(view.status, 'Mesh ready');
      expect(sceneMeshRelative(output.path), 'temp/model_surface.ply');
      final checkpoint = resumableJobAt(output.path)!;
      expect(checkpoint.completed, jobMesh);
      expect(nextJobStep(output.path, checkpoint), jobTexture);
      expect(projectSubtitle(output.path), 'Photogrammetry · Mesh ready');

      await File(path.join(bin.path, 'calls.log')).writeAsString('');
      final textured = await run(resume: true);

      expect(textured.status, startsWith('Done · '), reason: textured.logs);
      expect(calls(), ['texrecon']);
    });

    test('a limited alignment warns and continues', () async {
      await File(path.join(bin.path, 'limited-alignment')).create();

      final view = await run();

      expect(view.status, 'Mesh ready', reason: view.logs);
      expect(view.alignmentLimited, isTrue);
      expect(
        view.alignmentNote,
        contains('Limited alignment: 1 of 1 photos aligned, 500 points'),
      );
      expect(calls(), contains('DensifyPointCloud'));
    });

    test(
      'alignment that exits with an error is explained the same way',
      () async {
        await File(path.join(bin.path, 'fail-global_mapper')).create();

        final view = await run();

        expect(
          view.status,
          'Failed at camera alignment: COLMAP could not align the photos, so no camera model was built '
          '(COLMAP global_mapper exited with code 1)',
        );
        expect(calls(), isNot(contains('DensifyPointCloud')));
      },
    );

    test('a failure in the last step is reported at that step', () async {
      await File(path.join(bin.path, 'fail-texrecon')).create();

      expect((await run()).status, 'Mesh ready');
      final view = await run(resume: true);

      expect(view.status, 'Failed at texturing: texrecon exited with code 1');
    });

    test('an empty image folder stops at preparing photos', () async {
      await File(path.join(images.path, 'photo.jpg')).delete();

      final view = await run();

      expect(
        view.status,
        'Failed at preparing photos: no photos found in ${images.path}',
      );
      expect(calls(), ['fast_downscaler']);
    });

    test('splat training keeps only the result in the output folder', () async {
      final view = await run(splat: true);

      expect(view.status, startsWith('Done · '), reason: view.logs);
      final log = jobLog();
      expect(log, contains(path.join(bin.path, 'brush', 'brush_app')));
      expect(log, contains('--export-every $splat_training_steps'));
      expect(log, isNot(contains('160/300')));
      expect('Loading dataset'.allMatches(log).length, 1);
      expect(view.logs, isNot(contains('160/300')));
      expect('Loading dataset'.allMatches(view.logs).length, 1);
      final brushCall = calls().singleWhere(
        (call) => call.startsWith('brush '),
      );
      expect(
        brushCall,
        contains(
          '--total-steps $splat_training_steps --export-every $splat_training_steps',
        ),
      );
      expect(
        File(
          path.join(output.path, 'export_$splat_training_steps.ply'),
        ).existsSync(),
        isTrue,
      );
      expect(Directory(path.join(output.path, 'target')).existsSync(), isFalse);
      expect(
        Directory(
          path.join(cache.path, 'brush', 'target', 'autotune'),
        ).existsSync(),
        isTrue,
      );
    });

    test('a poor alignment stops splat training too', () async {
      await File(path.join(bin.path, 'poor-alignment')).create();

      final view = await run(splat: true);

      expect(view.status, startsWith('Failed at camera alignment:'));
      expect(calls().where((call) => call.startsWith('brush ')), isEmpty);
    });

    test('alignment without a model stops splat training too', () async {
      await File(path.join(bin.path, 'no-model')).create();

      final view = await run(splat: true);

      expect(view.status, startsWith('Failed at camera alignment:'));
      expect(calls().where((call) => call.startsWith('brush ')), isEmpty);
    });

    test(
      'learned matching asks for ALIKED and says the models are downloading',
      () async {
        final saved = feature_matching_type;
        addTearDown(() => feature_matching_type = saved);
        feature_matching_type = learnedMatchingType;

        final view = await run(
          modelCache: path.join(root.path, 'model-cache'),
          useGpu: true,
        );

        expect(view.status, 'Mesh ready');
        expect(
          view.stepTimes.join('\n'),
          contains('Downloading feature models'),
        );
        final gpu = featureGpuEnabled(
          learned: true,
          macOS: Platform.isMacOS,
          useGpu: true,
        );
        final log = jobLog();
        expect(log, contains('Downloading the feature models'));
        expect(log, contains('--FeatureExtraction.type $alikedExtractorType'));
        expect(log, contains('--FeatureMatching.type $alikedMatcherType'));
        expect(log, contains('--FeatureExtraction.use_gpu ${gpu ? 1 : 0}'));
        expect(log, contains('--FeatureMatching.use_gpu ${gpu ? 1 : 0}'));
        expect(log, contains('exhaustive_matcher'));
        expect('feature_extractor'.allMatches(log).length, 1);
        expect(log, isNot(contains('--FeatureExtraction.type SIFT')));
      },
    );

    test(
      'learned matching skips the download note when the models are cached',
      () async {
        final saved = feature_matching_type;
        addTearDown(() => feature_matching_type = saved);
        feature_matching_type = learnedMatchingType;
        final cache = Directory(path.join(root.path, 'model-cache'));
        await cache.create();
        await File(path.join(cache.path, alikedExtractorModelFile)).create();
        await File(path.join(cache.path, alikedMatcherModelFile)).create();

        final view = await run(modelCache: cache.path);

        expect(view.status, 'Mesh ready');
        final steps = view.stepTimes.join('\n');
        expect(steps, contains('Feature extraction'));
        expect(steps, contains('Feature matching'));
        expect(steps, isNot(contains('Downloading feature models')));
      },
    );

    test(
      'a failed model download is reported and is not replaced by SIFT',
      () async {
        final saved = feature_matching_type;
        addTearDown(() => feature_matching_type = saved);
        feature_matching_type = learnedMatchingType;
        await File(path.join(bin.path, 'download-fail')).create();

        final view = await run(modelCache: path.join(root.path, 'model-cache'));

        expect(
          view.status,
          'Failed at feature extraction: $learnedModelDownloadFailure (COLMAP feature_extractor exited with code 1)',
        );
        expect(calls(), ['fast_downscaler', 'colmap feature_extractor']);
        final log = jobLog();
        expect(log, contains('--FeatureExtraction.type $alikedExtractorType'));
        expect(log, isNot(contains('exhaustive_matcher')));
        expect(log, isNot(contains('--FeatureExtraction.type SIFT')));
      },
    );

    test(
      'a failed dense step resumes there without redoing alignment',
      () async {
        await File(path.join(bin.path, 'fail-DensifyPointCloud')).create();

        final view = await run();

        expect(view.status, contains('dense point cloud'));
        final saved = readJobFile(File(path.join(output.path, jobFileName)));
        expect(saved, isNotNull);
        expect(saved!.completed, jobOpenmvs);
        expect(saved.failed, jobDense);
        expect(saved.quality, 2);
        expect(saved.images, images.path);
        expect(saved.matching, feature_matching_type);

        await File(path.join(bin.path, 'fail-DensifyPointCloud')).delete();
        await File(path.join(bin.path, 'calls.log')).writeAsString('');
        final again = await run(resume: true);

        expect(again.status, 'Mesh ready', reason: again.logs);
        final againCalls = calls();
        expect(againCalls, isNot(contains('fast_downscaler')));
        expect(againCalls, isNot(contains('colmap feature_extractor')));
        expect(againCalls, isNot(contains('colmap exhaustive_matcher')));
        expect(againCalls, isNot(contains('colmap global_mapper')));
        expect(againCalls, contains('DensifyPointCloud'));
      },
    );

    test('an OpenMVS scene with no points fails at dense', () async {
      await File(path.join(bin.path, 'no-dense-points')).create();

      final view = await run();

      expect(
        view.status,
        'Failed at dense point cloud: DensifyPointCloud wrote no point cloud',
      );
      expect(calls(), isNot(contains('PoissonRecon')));
      final saved = readJobFile(File(path.join(output.path, jobFileName)));
      expect(saved?.completed, jobOpenmvs);
      expect(saved?.failed, jobDense);
    });

    test(
      'a turntable job resumes at dense with its saved text model',
      () async {
        await writeOutput('temp/images_scaled/photo.jpg', 'scaled photo');
        await writeOutput(
          'temp/sparse/0/cameras.txt',
          '1 SIMPLE_PINHOLE 64 48 50 32 24\n',
        );
        await writeOutput(
          'temp/sparse/0/images.txt',
          '1 1 0 0 0 0 0 4 1 photo.jpg\n\n',
        );
        await writeOutput(
          'temp/sparse/0/points3D.txt',
          '# No sparse points.\n',
        );
        await writeOutput(
          'temp/dense/sparse/images.bin',
          'undistorted cameras',
        );
        await writeOutput(
          'temp/dense/sparse/images.txt',
          'undistorted cameras',
        );
        await writeOutput('temp/dense/images/photo.jpg', 'undistorted photo');
        await writePhotoMask();
        await writePhotoMask(
          relative: 'temp/openmvs_masks/photo.mask.png',
          foreground: false,
        );
        await writeOutput('temp/depth0001.dmap', 'old unmasked depth map');
        await writeOutput('temp/images_scaled/project.nvm', 'NVM_V3');
        await writeOutput('temp/model_colmap.mvs', 'dense scene inputs');
        // OpenMVS can write the scene even when it fails to produce any points.
        await writeOutput('temp/model_dense.mvs', 'old scene without points');
        saveJob(completed: jobDense, failed: jobMesh, turntable: true);

        final view = await run(resume: true);

        expect(view.status, 'Mesh ready', reason: view.logs);
        expect(calls().take(2), [
          'colmap image_undistorter',
          'DensifyPointCloud',
        ]);
        expect(jobLog(), contains('Resuming from dense reconstruction.'));
        expect(jobLog(), contains('--ignore-mask-label 0'));
        final mask = File(
          path.join(output.path, 'temp', 'openmvs_masks', 'photo.mask.png'),
        );
        final pixels = raster.decodePng(await mask.readAsBytes())!;
        expect([pixels.getPixel(0, 0).r, pixels.getPixel(1, 0).r], [0, 255]);
        expect(
          File(path.join(output.path, 'temp', 'depth0001.dmap')).existsSync(),
          isFalse,
        );
      },
    );

    test(
      'an older turntable checkpoint rebuilds an incomplete camera model',
      () async {
        await writeOutput('temp/images_scaled/photo.jpg', 'scaled photo');
        await writePhotoMask();
        await writeOutput('temp/database.db', 'old feature database');
        await writeOutput('temp/sparse/0/images.bin', 'incomplete old model');
        await writeOutput('temp/sparse/0/images.txt', 'incomplete text model');
        saveJob(completed: jobMatch, turntable: true);

        final python = File(path.join(bin.path, 'rembg-venv', 'bin', 'python'));
        await python.create(recursive: true);
        await python.writeAsString(r'''#!/bin/sh
if [ "$1" = -c ]; then exit 0; fi
printf 'turntable poses\n' >> "$(dirname "$0")/../../calls.log"
while [ "$1" != --output ]; do shift; done
out=$2
printf '1 SIMPLE_PINHOLE 64 48 50 32 24\n' > "$out/cameras.txt"
printf '1 1 0 0 0 0 0 4 1 photo.jpg\n\n' > "$out/images.txt"
printf '# No sparse points.\n' > "$out/points3D.txt"
''');
        expect((await Process.run('chmod', ['+x', python.path])).exitCode, 0);

        final view = await run(resume: true);

        expect(view.status, 'Mesh ready', reason: view.logs);
        expect(jobLog(), contains('Resuming from camera alignment.'));
        expect(calls().take(2), [
          'turntable poses',
          'colmap image_undistorter',
        ]);
        expect(
          File(path.join(output.path, 'temp/sparse/0/images.bin')).existsSync(),
          isFalse,
        );
      },
    );

    test('a partly copied photo set is copied again', () async {
      await File(path.join(images.path, 'second.jpg')).writeAsString('b');
      final scaled = Directory(path.join(output.path, 'temp', 'images_scaled'));
      await scaled.create(recursive: true);
      await File(path.join(scaled.path, 'photo.jpg')).writeAsString('kept');
      saveJob(completed: jobPrepare);

      final view = await run(resume: true);

      expect(view.logs, contains('Resuming from preparing the photos.'));
      expect(calls().first, 'fast_downscaler');
    });

    test('a finished photo copy is not repeated', () async {
      await File(path.join(images.path, 'second.jpg')).writeAsString('b');
      final scaled = Directory(path.join(output.path, 'temp', 'images_scaled'));
      await scaled.create(recursive: true);
      await File(path.join(scaled.path, 'photo.jpg')).writeAsString('a');
      await File(path.join(scaled.path, 'second.jpg')).writeAsString('b');
      saveJob(completed: jobPrepare);

      final view = await run(resume: true);

      expect(view.logs, contains('Resuming from feature extraction.'));
      expect(calls(), isNot(contains('fast_downscaler')));
      expect(calls().first, 'colmap feature_extractor');
    });
  }, skip: Platform.isWindows ? 'uses POSIX shell scripts' : false);
}
