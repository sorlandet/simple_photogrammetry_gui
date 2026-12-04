import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';
import 'package:simple_photogrammetry_gui/utils/refined_turntable_project.dart';
import 'package:simple_photogrammetry_gui/utils/wheel_geometry.dart';

void main() {
  test(
    'refined project resumes from undistortion and preserves the baseline',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'refined-project-test-',
      );
      addTearDown(() => root.delete(recursive: true));
      final source = path.join(root.path, 'wheel');
      final target = path.join(root.path, 'wheel Refined poses');
      final original = JobRecord(
        images: path.join(source, 'images'),
        splat: false,
        quality: 2,
        matching: 'sequential_matcher',
        overlap: '30',
        meshing: 'poissonrecon',
        splatSteps: '30000',
        singleCamera: true,
        turntable: true,
        completed: jobTexture,
      );
      Future<void> save(String name, String value) async {
        final file = File(path.join(source, name));
        await file.parent.create(recursive: true);
        await file.writeAsString(value);
      }

      await save('images/frame_0001.png', 'original photo');
      await save('temp/images_scaled/frame_0001.png', 'prepared photo');
      await save('temp/image_masks/frame_0001.png.png', 'foreground mask');
      await save('temp/sparse/0/images.txt', 'baseline poses');
      await save('temp/model_dense.ply', 'baseline cloud');
      await save('turntable_capture.json', '{}');
      for (final name in ['cameras.txt', 'images.txt', 'points3D.txt']) {
        await save('temp/colmap_refined/sparse/$name', 'refined $name');
      }
      await save(
        'temp/colmap_refined/report.json',
        '{"guided_max_error_px":4}',
      );
      writeJobFileSync(File(path.join(source, jobFileName)), original);

      final job = await createRefinedTurntableProject(source, target, original);

      expect(job.images, path.join(target, 'images'));
      expect(nextJobStep(target, job), jobUndistort);
      expect(
        File(path.join(target, 'temp/sparse/0/images.txt')).readAsStringSync(),
        'refined images.txt',
      );
      expect(
        File(path.join(target, 'temp/image_masks/frame_0001.png.png'))
            .existsSync(),
        isTrue,
      );
      expect(
        File(path.join(target, 'temp/model_dense.ply')).existsSync(),
        isFalse,
      );
      expect(
        File(path.join(source, 'temp/sparse/0/images.txt')).readAsStringSync(),
        'baseline poses',
      );
      expect(
        File(path.join(source, 'temp/model_dense.ply')).readAsStringSync(),
        'baseline cloud',
      );

      for (final name in ['cameras.txt', 'points3D.txt']) {
        await save('temp/sparse/0/$name', 'baseline $name');
      }
      final dimensions = WheelGeometry.fromText('460', '228', '114.3');
      final fit = path.relative(dimensions.fitDirectory(source), from: source);
      for (final name in ['cameras.txt', 'images.txt', 'points3D.txt']) {
        await save('$fit/sparse/$name', 'rim $name');
      }
      await save('$fit/masks/frame_0001.png.png', 'clipped foreground mask');
      await save('$fit/report.json', '{"method":"rim_geometry"}');
      await save('$fit/turntable_capture.json', '{"tilt_degrees":44.5}');

      for (final useFitted in [false, true]) {
        final destination = path.join(root.path, 'rim-$useFitted');
        final branch = await createRefinedTurntableProject(
          source,
          destination,
          original,
          geometry: dimensions,
          useFittedRimPoses: useFitted,
        );
        expect(nextJobStep(destination, branch), jobUndistort);
        expect(
          File(path.join(destination, 'temp/image_masks/frame_0001.png.png'))
              .readAsStringSync(),
          'clipped foreground mask',
        );
        expect(
          File(path.join(destination, 'temp/sparse/0/images.txt'))
              .readAsStringSync(),
          useFitted ? 'rim images.txt' : 'baseline poses',
        );
        expect(
          File(path.join(destination, 'turntable_capture.json'))
              .readAsStringSync(),
          useFitted ? '{"tilt_degrees":44.5}' : '{}',
        );
        expect(activeRefinedPoseReport(destination).existsSync(), useFitted);
        expect(WheelGeometry.read(destination)?.pcd, 114.3);
      }
      expect(
        File(path.join(source, 'temp/image_masks/frame_0001.png.png'))
            .readAsStringSync(),
        'foreground mask',
      );
    },
  );
}
