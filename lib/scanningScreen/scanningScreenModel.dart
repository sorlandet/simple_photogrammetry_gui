import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:isolate';

import 'package:hexcolor/hexcolor.dart';
import 'package:path_provider/path_provider.dart';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_photogrammetry_gui/main.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/alignment_quality.dart';
import 'package:simple_photogrammetry_gui/utils/brush_progress.dart';
import 'package:simple_photogrammetry_gui/utils/dense_progress.dart';
import 'package:simple_photogrammetry_gui/utils/feature_matching.dart';
import 'package:simple_photogrammetry_gui/utils/job_log.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';
import 'package:simple_photogrammetry_gui/utils/step_times.dart';
import 'package:simple_photogrammetry_gui/utils/tool_directory.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_masks.dart';
import 'package:simple_photogrammetry_gui/utils/copyImageFolder.dart';
import 'dart:math';

import 'package:simple_photogrammetry_gui/utils/downloadResource.dart';
import 'package:simple_photogrammetry_gui/utils/extractZip.dart';
import 'package:simple_photogrammetry_gui/utils/getCoreCountForMemoryIntensiveTaks.dart';
import 'package:simple_photogrammetry_gui/utils/removeSpacesFromFileNames.dart';
import 'package:simple_photogrammetry_gui/utils/renameDirectory.dart';
import 'package:simple_photogrammetry_gui/utils/renameFile.dart';

class ScanningScreenModel {
  ScanningScreenModel({this.executableDirectory, this.modelCacheDirectory});

  final String? executableDirectory;

  /// Folder COLMAP caches downloaded feature models in. Tests pass their own.
  final String? modelCacheDirectory;

  List runningProcesses = [];

  /// Log of the job in progress, in its output folder. Null when no job is running.
  JobLog? _jobLog;

  /// Saved settings and the last finished step. Null before a job starts.
  JobRecord? _job;
  File? _jobFile;
  String? _resumeFrom;
  String? _currentStep;
  bool _resuming = false;

  StepClock _steps = StepClock();
  DenseReader _dense = DenseReader();

  var view;

  // Helper programs the photogrammetry pipeline runs on macOS, relative to
  // the tools folder. Brush is left out because only Gaussian splatting uses it.
  static const _macOSTools = [
    "colmap",
    "OpenMVS/InterfaceCOLMAP",
    "OpenMVS/DensifyPointCloud",
    "OpenMVS/ReconstructMesh",
    "PoissonRecon",
    "SurfaceTrimmer",
    "texrecon",
    "fast_downscaler",
    "decimateMesh",
  ];

  /// Where the helper programs live on macOS and Linux.
  String get toolDirectory => _getAppDir();

  List<ToolLocation> _toolLocations() => toolLocations(
    macOS: Platform.isMacOS,
    configuredDirectory: executableDirectory,
    environment: Platform.environment,
    resolvedExecutable: Platform.resolvedExecutable,
  );

  String _modelCache() =>
      modelCacheDirectory ??
      learnedModelCacheDirectory(
        Platform.environment,
        windows: Platform.isWindows,
      );

  String _getAppDir() => selectToolDirectory(
    _toolLocations(),
    requiredTools: Platform.isMacOS ? _macOSTools : const [],
    exists: pathExists,
  );

  showAlert(
    ColorScheme colorScheme,
    BuildContext context,
    String title,
    List<Widget> buttons, {
    String? desc,
    Widget? content,
    double height = 100,
  }) {
    var alert = AlertDialog(
      backgroundColor: HexColor("#282828"),
      title: ConstrainedBox(
        child: Text(
          title,
          style: TextStyle(color: HexColor("#ebdbb2")),
          textAlign: TextAlign.center,
        ),
        constraints: BoxConstraints(maxWidth: 600),
      ),
      titlePadding: EdgeInsets.all(16),
      content: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          desc != null
              ? Text(desc, style: TextStyle(color: HexColor("#ebdbb2")))
              : Container(),
          content ?? Container(),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: buttons),
        ],
      ),
    );
    showDialog(context: context, builder: (_) => alert);
  }

  _prepFolders(String outputPath) async {
    await Directory(
      path.join(outputPath, "temp", "sparse"),
    ).create(recursive: true);
    await Directory(
      path.join(outputPath, "temp", "dense", "sparse"),
    ).create(recursive: true);
    await File(
      path.join(outputPath, "temp", "database.db"),
    ).create(recursive: true);
  }

  scanningProcess(
    dynamic view,
    String imagesPath,
    String outputPath,
    int qualityLevel,
    bool photogrammetry_or_splat, {
    bool resume = false,
    String? matching,
    bool singleCamera = false,
    bool turntable = false,
  }) async {
    this.view = view;

    final directory = (await getApplicationSupportDirectory()).path;

    if ((await checkDependencies(view))) {
      _jobLog = JobLog(File(path.join(outputPath, jobLogFileName)));
      _jobLog!.write("job started");
      _jobLog!.flush();
      _steps = StepClock();
      view.stepTimes = <String>[];
      view.denseProgress = null;
      try {
        view.alignmentNote = "";
        view.alignmentLimited = false;
        String appDir = _getAppDir();

        // Get Dependency Folders on Windows & Linux
        String colmapPath = Platform.isWindows
            ? path.join(directory, "colmap", "bin", "colmap.exe")
            : path.join(appDir, "colmap");

        String brushPath = Platform.isWindows
            ? path.join(directory, "brush", "brush_app.exe")
            : path.join(appDir, "brush", "brush_app");

        String openMvsPath = Platform.isWindows
            ? path.join(directory, 'openMVS')
            : path.join(appDir, 'OpenMVS');

        String decimateMeshPath = Platform.isWindows
            ? path.join(directory, 'decimateMesh.exe')
            : path.join(appDir, 'decimateMesh');

        String poissonRecon = Platform.isWindows
            ? path.join(directory, 'PoissonRecon.exe')
            : path.join(appDir, 'PoissonRecon');

        String surfaceTrimmer = Platform.isWindows
            ? path.join(directory, 'SurfaceTrimmer.exe')
            : path.join(appDir, 'SurfaceTrimmer');

        String mvsTexturing = Platform.isWindows
            ? path.join(directory, 'texrecon', 'texrecon.exe')
            : path.join(appDir, 'texrecon');

        String fastDownscaler = Platform.isWindows
            ? path.join(directory, 'fast_downscaler', 'fast_downscaler.exe')
            : path.join(appDir, 'fast_downscaler');

        // The macOS dependency check covers photogrammetry only, so splat mode
        // checks for Brush before COLMAP spends minutes on the images.
        if (photogrammetry_or_splat &&
            Platform.isMacOS &&
            !File(brushPath).existsSync()) {
          view.status =
              "Failed: Brush is missing - run bash macos_compilation_scripts/build_tools.sh";
          view.setState(() {});
          return;
        }

        String databasePath = path.join(outputPath, 'temp', 'database.db');
        String glomapDatabasePath = path.join(
          outputPath,
          'temp',
          'global_database.db',
        );

        int totalStepNumber = 10;

        if (photogrammetry_or_splat) {
          totalStepNumber = 4;
        }

        _job = null;
        _resumeFrom = null;
        _currentStep = null;
        _resuming = false;
        _jobFile = File(path.join(outputPath, jobFileName));
        if (resume) {
          final saved = readJobFile(_jobFile!);
          if (saved != null) {
            imagesPath = saved.images;
            qualityLevel = saved.quality;
            photogrammetry_or_splat = saved.splat;
            feature_matching_type = saved.matching;
            sequential_matcher_overlap = saved.overlap;
            meshing_type = saved.meshing;
            splat_training_steps = saved.splatSteps;
            _job = saved;
            _resuming = true;
            _resumeFrom = nextJobStep(outputPath, saved);
            if (_resumeFrom == null) {
              _succeed();
              return;
            }
            _log('Resuming from ${stepTitle(_resumeFrom!)}.');
          }
        }
        if (_job == null) {
          _resuming = false;
          _resumeFrom = jobPrepare;
          _job = JobRecord(
            images: imagesPath,
            splat: photogrammetry_or_splat,
            quality: qualityLevel,
            matching: matching ?? feature_matching_type,
            overlap: sequential_matcher_overlap,
            meshing: meshing_type,
            splatSteps: splat_training_steps,
            singleCamera: singleCamera,
            turntable: turntable,
          );
          writeJobFileSync(_jobFile!, _job!);
        }

        await _prepFolders(outputPath);

        List maximagesizes = [-1, 3000, 2000];

        final resizedImagePath = path.join(outputPath, "temp", "images_scaled");

        await Directory(resizedImagePath).create(recursive: true);

        if (_go(jobPrepare)) {
          _currentStep = jobPrepare;
          if (maximagesizes[qualityLevel] != -1) {
            _setStatus("0/$totalStepNumber Copy & Resize Images");

            int threads = max(1, Platform.numberOfProcessors - 1);

            if (!await _runStep("preparing photos", fastDownscaler, [
              imagesPath,
              resizedImagePath,
              maximagesizes[qualityLevel].toString(),
              threads.toString(),
            ])) {
              return;
            }
          } else {
            _setStatus("0/$totalStepNumber Copy Images");

            await copyImageFolder(imagesPath, resizedImagePath, () {
              return view.stop;
            });
          }

          removeSpacesFromFileNames(resizedImagePath, () {
            return view.stop;
          });

          if (!copiedPhotosComplete(
            photoNamesIn(imagesPath),
            photoSizesIn(resizedImagePath),
          )) {
            _fail("preparing photos", "no photos found in $imagesPath");
            return;
          }
          _complete(jobPrepare);
        }

        imagesPath = resizedImagePath;

        final modelColmapFile = File(
          path.join(outputPath, "temp", "model_colmap.mvs"),
        );

        final skipFinishedColmap = !resume && await modelColmapFile.exists();
        if (!skipFinishedColmap &&
            (_go(jobExtract) || _go(jobMatch) || _go(jobAlign))) {
          final job = _job!;
          final learned = isLearnedMatching(job.matching);
          final cache = _modelCache();
          bool modelReady(String fileName) => learnedModelReady(
            cache,
            fileName,
            (modelPath) => File(modelPath).existsSync(),
          );
          final extractorReady = modelReady(alikedExtractorModelFile);
          final matcherReady = modelReady(alikedMatcherModelFile);
          // A failed download stops the job. Nothing here retries the step
          // with SIFT, which would hide the failure.
          var downloadFailed = false;
          String? watchDownload(String line) {
            if (learnedDownloadFailed(line)) downloadFailed = true;
            return line;
          }

          String? explainDownload() =>
              downloadFailed ? learnedModelDownloadFailure : null;

          if (learned && (!extractorReady || !matcherReady)) {
            _log("Downloading the feature models. The next run reuses them.");
          }

          String featureExtractorThreads = global_max_cpu_threads;

          if (gpu_cpu_type == "cpu" && global_max_cpu_threads == "-1") {
            featureExtractorThreads = (await calculateRamIntensiveCoreCount())
                .toString();
          }

          if (_go(jobExtract) && gpu_cpu_type == "cpu") {
            _log(
              "Using $featureExtractorThreads threads for Feature Extraction (-1 = All)",
            );
          }

          final gpu = featureGpuEnabled(
            learned: learned,
            macOS: Platform.isMacOS,
            useGpu: view.useGpu,
          );
          final placeTurntableCameras = job.usesTurntablePoses && _go(jobAlign);

          if (_go(jobExtract) || placeTurntableCameras) {
            _currentStep = placeTurntableCameras ? jobAlign : jobExtract;
            final maskDirectory = path.join(outputPath, "temp", "image_masks");
            if (job.turntable && !masksCoverPhotos(imagesPath, maskDirectory)) {
              _setStatus("1/$totalStepNumber Cutting out the background");
              final weights = findBriaModel(
                toolDirectory: appDir,
                currentDirectory: Directory.current.path,
                home: Platform.environment["HOME"],
              );
              final rembg = findRembgPython(
                windows: Platform.isWindows,
                toolDirectory: appDir,
                currentDirectory: Directory.current.path,
                pathVariable: Platform.environment["PATH"],
              );
              final script = findTurntableScript(
                currentDirectory: Directory.current.path,
                toolDirectory: appDir,
              );
              if (weights == null) {
                _fail(
                  "cutting out the background",
                  missingBriaModelMessage(
                    toolDirectory: appDir,
                    currentDirectory: Directory.current.path,
                    home: Platform.environment["HOME"],
                  ),
                );
                return;
              }
              if (rembg.executable == null) {
                _fail(
                  "cutting out the background",
                  missingRembgMessage(rembg.looked),
                );
                return;
              }
              if (script == null) {
                _fail(
                  "cutting out the background",
                  missingTurntableScriptMessage(
                    currentDirectory: Directory.current.path,
                    toolDirectory: appDir,
                  ),
                );
                return;
              }
              await Directory(maskDirectory).create(recursive: true);
              if (!await _runStep(
                "cutting out the background",
                rembg.executable!,
                turntableMaskArguments(
                  script: script,
                  model: weights,
                  images: imagesPath,
                  masks: maskDirectory,
                ),
                logLine: (line) {
                  final progress = parseMaskProgress(line);
                  if (progress == null) return line;
                  view.status =
                      "1/$totalStepNumber Cutting out the background… ${progress.done}/${progress.total}";
                  view.setState(() {});
                  return null;
                },
              )) {
                return;
              }
              if (!masksCoverPhotos(imagesPath, maskDirectory)) {
                _fail(
                  "cutting out the background",
                  "a mask is missing for one of the photos",
                );
                return;
              }
            } else if (job.turntable) {
              _log("Using the masks already cut out.");
            }
            if (placeTurntableCameras) {
              _setStatus("3/$totalStepNumber Placing cameras on the turn");
              final posesScript = findTurntablePosesScript(
                currentDirectory: Directory.current.path,
                toolDirectory: appDir,
              );
              final python = findRembgPython(
                windows: Platform.isWindows,
                toolDirectory: appDir,
                currentDirectory: Directory.current.path,
                pathVariable: Platform.environment["PATH"],
              );
              if (posesScript == null) {
                _fail(
                  "camera alignment",
                  "The turntable pose script was not found.",
                );
                return;
              }
              if (python.executable == null) {
                _fail("camera alignment", missingRembgMessage(python.looked));
                return;
              }
              final sparse = Directory(path.join(outputPath, "temp", "sparse"));
              final model = Directory(path.join(sparse.path, "0"));
              final staged = await sparse.createTemp("turntable-");
              final capture = File(
                path.join(outputPath, turntableCaptureFileName),
              );
              try {
                if (!await _runStep(
                  "camera alignment",
                  python.executable!,
                  turntablePoseArguments(
                    script: posesScript,
                    images: imagesPath,
                    masks: maskDirectory,
                    output: staged.path,
                    capture: capture.existsSync() ? capture.path : null,
                  ),
                  outputs: [
                    for (final name in [
                      "cameras.txt",
                      "images.txt",
                      "points3D.txt",
                    ])
                      path.join(staged.path, name),
                  ],
                  failure:
                      "the turn of the disk could not be read from the frames",
                )) {
                  return;
                }
                // COLMAP prefers binary files when both formats are present.
                if (await model.exists()) await model.delete(recursive: true);
                await staged.rename(model.path);
              } finally {
                if (await staged.exists()) await staged.delete(recursive: true);
              }
              _complete(jobAlign);
            } else {
              _setStatus(
                "1/$totalStepNumber ${extractionStepLabel(learned: learned, downloading: learned && !extractorReady)}",
              );

              if (!await _runStep(
                "feature extraction",
                colmapPath,
                featureExtractionArguments(
                  databasePath: databasePath,
                  imagesPath: imagesPath,
                  threads: featureExtractorThreads,
                  useGpu: gpu,
                  learned: learned,
                  singleCamera: job.singleCamera,
                  maskPath: job.turntable ? maskDirectory : null,
                ),
                logLine: learned ? watchDownload : null,
                explainFailure: learned ? explainDownload : null,
              )) {
                return;
              }
              _complete(jobExtract);
            }
          }

          if (_go(jobMatch)) {
            _currentStep = jobMatch;
            downloadFailed = false;
            _setStatus(
              "2/$totalStepNumber ${matchingStepLabel(learned: learned, downloading: learned && !matcherReady)}",
            );

            if (!await _runStep(
              "feature matching",
              colmapPath,
              featureMatchingArguments(
                matchingType: job.matching,
                databasePath: databasePath,
                threads: global_max_cpu_threads,
                useGpu: gpu,
                sequentialOverlap: job.overlap,
              ),
              logLine: learned ? watchDownload : null,
              explainFailure: learned ? explainDownload : null,
            )) {
              return;
            }
            _complete(jobMatch);
          }

          if (!job.usesTurntablePoses && _go(jobAlign)) {
            _currentStep = jobAlign;
            _setStatus("3/$totalStepNumber Aligning Cameras with Glomap");

            final sourceFile = File(databasePath);

            if (await sourceFile.exists()) {
              await sourceFile.copy(glomapDatabasePath);
            }

            if (!await _runStep("camera alignment", colmapPath, [
              "view_graph_calibrator",
              "--database_path",
              glomapDatabasePath,
            ])) {
              return;
            }
          }
        }

        // global_mapper writes the cameras it could place as model 0, and exits
        // with an error, or writes nothing, when it can place too few.
        const noModel =
            "COLMAP could not align the photos, so no camera model was built";

        if (photogrammetry_or_splat) {
          if (_go(jobAlign)) {
            _currentStep = jobAlign;
            if (!await _runStep(
              "camera alignment",
              colmapPath,
              globalMapperArguments(
                databasePath: glomapDatabasePath,
                imagesPath: imagesPath,
                outputPath: imagesPath,
                turntable: _job?.turntable ?? false,
              ),
              outputs: [path.join(imagesPath, "0", "images.bin")],
              failure: noModel,
            )) {
              return;
            }
            if (!await _rateAlignment(path.join(imagesPath, "0"), imagesPath)) {
              return;
            }
            _complete(jobAlign);
          }

          if (_go(jobTrain)) {
            _currentStep = jobTrain;
            _setStatus("4/$totalStepNumber Training Splat");

            // Brush saves a snapshot every 5,000 steps unless told otherwise; only
            // the result is wanted. It also keeps a GPU kernel tuning cache
            // (target/autotune) in its working folder, so it runs from the cache
            // folder, where later runs reuse it.
            final brushWorkingFolder = path.join(
              (await getApplicationCacheDirectory()).path,
              "brush",
            );
            await Directory(brushWorkingFolder).create(recursive: true);
            final steps = int.tryParse(splat_training_steps);

            final (brushCommand, brushArguments) = withTerminal(brushPath, [
              imagesPath,
              "--export-path",
              outputPath,
              "--total-steps",
              splat_training_steps,
              "--export-every",
              splat_training_steps,
            ]);
            String lastBrushMessage = "";
            final trained = await _runStep(
              "splat training",
              brushCommand,
              brushArguments,
              tool: "Brush",
              outputs: [
                if (steps != null) path.join(outputPath, "export_$steps.ply"),
              ],
              workingFolder: brushWorkingFolder,
              logLine: (line) {
                final progress = parseBrushProgress(line);
                if (progress != null) {
                  view.splatProgress = progress;
                  view.setState(() {});
                  return null;
                }
                // Spinners redraw the same message several times a second; log it once.
                final message = brushMessage(line);
                if (message.isEmpty || message == lastBrushMessage) return null;
                lastBrushMessage = message;
                view.splatCount = parseSplatCount(message) ?? view.splatCount;
                return message;
              },
            );
            view.splatProgress = null;
            view.splatCount = null;
            if (!trained) {
              view.setState(() {});
              return;
            }
            _complete(jobTrain);
          }

          _succeed();
          return;
        } else {
          if (!skipFinishedColmap &&
              _go(jobAlign) &&
              !_job!.usesTurntablePoses) {
            _currentStep = jobAlign;
            if (!await _runStep(
              "camera alignment",
              colmapPath,
              globalMapperArguments(
                databasePath: glomapDatabasePath,
                imagesPath: imagesPath,
                outputPath: path.join(outputPath, "temp", "sparse"),
                turntable: _job?.turntable ?? false,
              ),
              outputs: [
                path.join(outputPath, "temp", "sparse", "0", "images.bin"),
              ],
              failure: noModel,
            )) {
              return;
            }
            if (!await _rateAlignment(
              path.join(outputPath, "temp", "sparse", "0"),
              imagesPath,
            )) {
              return;
            }
            _complete(jobAlign);
          }

          if (!skipFinishedColmap && _go(jobUndistort)) {
            _currentStep = jobUndistort;
            _setStatus("4/$totalStepNumber Undistorting Images");

            if (!await _runStep(
              "undistorting images",
              colmapPath,
              [
                "image_undistorter",
                "--image_path",
                imagesPath,
                "--input_path",
                path.join(outputPath, "temp", "sparse", "0"),
                "--output_path",
                path.join(outputPath, "temp", "dense"),
                "--output_type",
                "COLMAP",
              ],
              outputs: [
                path.join(outputPath, "temp", "dense", "sparse", "images.bin"),
              ],
            )) {
              return;
            }
            if (_job!.turntable) {
              final masks = Directory(
                path.join(outputPath, "temp", openMvsMasksFolderName),
              );
              if (await masks.exists()) await masks.delete(recursive: true);
            }
            _complete(jobUndistort);
          }

          if (!skipFinishedColmap && _go(jobConvertTxt)) {
            _currentStep = jobConvertTxt;
            _setStatus("5.1/$totalStepNumber Converting Project");

            if (!await _runStep(
              "converting the project",
              colmapPath,
              [
                "model_converter",
                "--input_path",
                path.join(outputPath, "temp", "dense", "sparse"),
                "--output_path",
                path.join(outputPath, "temp", "dense", "sparse"),
                "--output_type",
                "TXT",
              ],
              outputs: [
                path.join(outputPath, "temp", "dense", "sparse", "images.txt"),
              ],
            )) {
              return;
            }
            _complete(jobConvertTxt);
          }

          if (!skipFinishedColmap && _go(jobConvertNvm)) {
            _currentStep = jobConvertNvm;
            _setStatus("5.2/$totalStepNumber Converting Project");

            if (!await _runStep(
              "converting the project",
              colmapPath,
              [
                "model_converter",
                "--input_path",
                path.join(outputPath, "temp", "dense", "sparse"),
                "--output_path",
                path.join(imagesPath, "project.nvm"),
                "--output_type",
                "NVM",
              ],
              outputs: [path.join(imagesPath, "project.nvm")],
            )) {
              return;
            }
            _complete(jobConvertNvm);
          }

          if (!skipFinishedColmap && _go(jobOpenmvs)) {
            _currentStep = jobOpenmvs;
            _setStatus("6/$totalStepNumber Converting Project to OpenMVS");

            if (!await _runStep(
              "converting the project",
              path.join(openMvsPath, "InterfaceCOLMAP"),
              [
                "--working-folder",
                path.join(outputPath, "temp", "dense"),
                "--input-file",
                path.join(outputPath, "temp", "dense"),
                "--output-file",
                path.join(outputPath, "temp", "model_colmap.mvs"),
              ],
              outputs: [path.join(outputPath, "temp", "model_colmap.mvs")],
            )) {
              return;
            }
            _complete(jobOpenmvs);
          }
        }

        if (_resuming &&
            _go(jobDense) &&
            (!_marked(jobDense) || !jobOutputReady(outputPath, _job!, jobDense))) {
          for (final name in ["model_dense.mvs", "model_dense.ply"]) {
            final leftover = File(path.join(outputPath, "temp", name));
            if (leftover.existsSync()) leftover.deleteSync();
          }
        }

        if (_go(jobDense)) {
          _currentStep = jobDense;
          String? openMvsMasks;
          if (_job?.turntable ?? false) {
            openMvsMasks = await _prepareOpenMvsMasks(colmapPath, outputPath);
            if (openMvsMasks == null) return;
          }
          List denseQualityLevels = [2560, 1920, 1024];

          int maxImgResolution = denseQualityLevels[qualityLevel];
          int denseRetrys = 1;

          while (!File(
            path.join(outputPath, "temp", "model_dense.mvs"),
          ).existsSync()) {
            if (denseRetrys == 1) {
              _setStatus("7/$totalStepNumber Densifying Point Cloud");
            } else {
              _setStatus(
                "7/$totalStepNumber Densifying Point Cloud failed, retrying with a max image resolution of $maxImgResolution",
              );
            }

            if (Platform.isWindows) {
              final tempDirectory = Directory(path.join(outputPath, "temp"));
              await for (final entry in tempDirectory.list()) {
                if (entry is File && path.extension(entry.path) == ".dmap") {
                  await entry.delete();
                }
              }
            }

            _dense = DenseReader();
            final denseArguments = <String>[
              "--input-file",
              path.join(outputPath, "temp", "model_colmap.mvs"),
              "--working-folder",
              path.join(outputPath, "temp"),
              "--output-file",
              path.join(outputPath, "temp", "model_dense.mvs"),
              "--max-resolution",
              maxImgResolution.toString(),
              //  "--crop-to-roi", "0",
              "--roi-border",
              "10",
              if (openMvsMasks != null) ...[
                "--mask-path",
                openMvsMasks,
                "--ignore-mask-label",
                "0",
              ],
            ];
            if (_job?.turntable ?? false) {
              final scene = File(
                path.join(outputPath, "temp", "model_colmap.mvs"),
              );
              final lines = turntableNeighborLines(await scene.readAsBytes());
              if (lines.isNotEmpty) {
                final neighbors = File(
                  path.join(outputPath, "temp", "turntable_neighbors.txt"),
                );
                await neighbors.writeAsString("${lines.join('\n')}\n");
                denseArguments.addAll([
                  "--view-neighbors-file",
                  neighbors.path,
                ]);
              }
            }
            await runCommand(
              path.join(openMvsPath, "DensifyPointCloud"),
              denseArguments,
              logLine: (line) {
                final progress = _dense.read(line);
                if (progress == null) return line;
                view.denseProgress = progress;
                view.setState(() {});
                return line;
              },
            );

            if (denseRetrys == 5 &&
                !File(
                  path.join(outputPath, "temp", "model_dense.mvs"),
                ).existsSync()) {
              _fail(
                "dense point cloud",
                "DensifyPointCloud built no point cloud in 5 attempts",
              );
              return;
            }
            denseRetrys++;
            maxImgResolution = (maxImgResolution * 0.7).floor();
          }
          if (!jobOutputReady(outputPath, _job!, jobDense)) {
            _fail("dense point cloud", "DensifyPointCloud wrote no point cloud");
            return;
          }
          _complete(jobDense);
        }

        if (_resuming && _go(jobMesh) && !_marked(jobMesh)) {
          for (final name in ["model_surface.ply", "model_surface.mvs"]) {
            final leftover = File(path.join(outputPath, "temp", name));
            if (leftover.existsSync()) leftover.deleteSync();
          }
        }

        if (_go(jobMesh)) {
          _currentStep = jobMesh;
          final denseCloud = File(path.join(outputPath, "temp", "model_dense.ply"));
          if (meshing_type == "poissonrecon" && !denseCloud.existsSync()) {
            _fail(
              "mesh",
              "DensifyPointCloud wrote no point cloud, so there is nothing to mesh",
            );
            return;
          }
          List mesh_recon_quality_levels = [12, 11, 10];

          double decimationFactorMeshRecon = 1;
          int meshReconRetrys = 1;

          while (!File(
                path.join(outputPath, "temp", "model_surface.mvs"),
              ).existsSync() &&
              !File(
                path.join(outputPath, "temp", "model_surface.ply"),
              ).existsSync()) {
            if (decimationFactorMeshRecon == 1.0) {
              _setStatus("9/$totalStepNumber Reconstructing Mesh");
            } else {
              _setStatus(
                "9/$totalStepNumber Reconstructing Mesh failed, retrying with decimation factor $meshReconRetrys",
              );
            }

            if (meshing_type == "poissonrecon") {
              List<String> poissonReconArguments = [
                "--in",
                path.join(outputPath, "temp", "model_dense.ply"),
                "--out",
                path.join(outputPath, "temp", "model_surface.ply"),
                "--depth",
                "${mesh_recon_quality_levels[qualityLevel]}",
                "--density",
              ]..addAll(poissonExtraFlags.split(" "));

              await runCommand(poissonRecon, poissonReconArguments);
            } else {
              await runCommand(
                path.join(openMvsPath, "ReconstructMesh"),
                [
                  "--input-file",
                  path.join(outputPath, "temp", "model_dense.mvs"),
                  "--working-folder",
                  path.join(outputPath, "temp"),
                  "--output-file",
                  "model_surface.mvs",
                  "-d",
                  (2.0 + (double.parse(meshReconRetrys.toString()) / 2))
                      .toString(),
                ]..addAll(meshingExtraFlags.split(" ")),
              );
            }

            if (meshReconRetrys == 10 &&
                !File(
                  path.join(outputPath, "temp", "model_surface.mvs"),
                ).existsSync() &&
                !File(
                  path.join(outputPath, "temp", "model_surface.ply"),
                ).existsSync()) {
              _fail(
                "mesh",
                "${meshing_type == "poissonrecon" ? "PoissonRecon" : "ReconstructMesh"} built no mesh in 10 attempts",
              );
              return;
            }
            meshReconRetrys++;
          }
          _complete(jobMesh);
        }

        if (_go(jobMesh) || _go(jobTrim) || _go(jobDecimate)) {
          _setStatus("9/$totalStepNumber Reconstructing Mesh");
        }

        if (meshing_type == "poissonrecon") {
          if (_go(jobTrim)) {
            _currentStep = jobTrim;
            List<String> surfaceTrimerArguments = [
              "--in",
              path.join(outputPath, "temp", "model_surface.ply"),
              "--out",
              path.join(outputPath, "temp", "model_surface_cleaned.ply"),
              "--trim",
              "4",
              "--ascii",
            ]..addAll(surfaceTrimmerExtraFlags.split(" "));

            if (!await _runStep(
              "mesh",
              surfaceTrimmer,
              surfaceTrimerArguments,
              outputs: [
                path.join(outputPath, "temp", "model_surface_cleaned.ply"),
              ],
            )) {
              return;
            }
            _complete(jobTrim);
          }

          if (_go(jobDecimate)) {
            _currentStep = jobDecimate;
            List decimationLevels = [0.01, 0.03, 0.1];

            List<String> decimateMeshArgs = [
              "-m",
              path.join(outputPath, "temp", "model_surface_cleaned.ply"),
              "-o",
              path.join(outputPath, "temp"),
              "-t",
              decimationLevels[qualityLevel].toString(),
            ];

            if (!await _runStep(
              "mesh",
              decimateMeshPath,
              decimateMeshArgs,
              outputs: [
                path.join(outputPath, "temp", "model_surface_decimated.ply"),
              ],
            )) {
              return;
            }
            _complete(jobDecimate);
          }
        }

        if (_go(jobTexture)) {
          // A run that stopped at the mesh asks before the long texturing step.
          // Resume from texturing is the confirmation, so it does not ask again.
          if (_resumeFrom != jobTexture && !await _confirmTexture()) {
            _recordStep();
            view.status =
                "Mesh ready. Texturing waits until you confirm it.";
            _jobLog?.write(view.status);
            _jobLog?.flush();
            view.setState(() {});
            return;
          }
          _currentStep = jobTexture;
          _setStatus("10/$totalStepNumber Texturing Mesh");

          if (!await _runStep(
            "texturing",
            mvsTexturing,
            [
              "--keep_unseen_faces",
              path.join(imagesPath, "project.nvm"),
              path.join(
                outputPath,
                "temp",
                "${meshing_type == "poissonrecon" ? "model_surface_decimated" : "model_surface"}.ply",
              ),
              path.join(outputPath, "textured"),
            ],
            workingFolder: path.join(outputPath, "temp", "dense", "images"),
            outputs: [path.join(outputPath, "textured.obj")],
          )) {
            return;
          }
          _complete(jobTexture);
        }

        _succeed();
      } finally {
        _jobLog?.flush();
        _jobLog = null;
      }
    }
  }

  /// Adds a line to the window log and to the job's log file.
  void _log(String text) {
    view.logs = "$text\n${view.logs}";
    view.setState(() {});
    _jobLog?.write(text);
  }

  /// Runs a helper program and returns its exit code, or null when it could not
  /// be started. logLine returns the text to log for an output line, or null to
  /// leave it out.
  Future<int?> runCommand(
    String command,
    List<String> attr, {
    String? workingFolder,
    String? Function(String line)? logLine,
  }) async {
    if (view.stop) {
      view.status = "";
      view.setState(() {});
      throw "User Stopped Scanning Process";
    }

    // On disk before the program starts, so a crash still shows what was run.
    _jobLog?.command(command, attr);

    final Process process;
    try {
      process = await Process.start(
        command,
        attr,
        workingDirectory: workingFolder,
      );
    } catch (e) {
      _log("Flutter Error: $e");
      _jobLog?.flush();
      return null;
    }
    runningProcesses.add(process);

    void log(String line) {
      final text = logLine == null ? line : logLine(line);
      // Null leaves the line out of the window and the file. Brush uses that
      // for progress it redraws several times a second, and for a repeated line.
      if (text != null) _log(text);
    }

    // Wait for the output as well as the exit, so the last lines are logged
    // before the caller looks at the result. A child the program left running
    // can keep the output open, so the wait is limited.
    try {
      final output = Future.wait([
        process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .forEach(log),
        process.stderr
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .forEach(log),
      ]);
      final code = await process.exitCode;
      await output.timeout(
        const Duration(seconds: 5),
        onTimeout: () => const [],
      );
      return code;
    } finally {
      runningProcesses.remove(process);
      _jobLog?.flush();
    }
  }

  /// Rates the sparse model against the photos COLMAP was given. A poor
  /// alignment stops the job here, before dense reconstruction or splat
  /// training. A result that cannot be read does not stop the job.
  Future<bool> _rateAlignment(
    String modelDirectory,
    String imagesDirectory,
  ) async {
    final turntable = _job?.turntable ?? false;
    final quality = readAlignmentQuality(
      modelDirectory,
      countPhotos(imagesDirectory),
      turntable: turntable,
    );
    if (quality == null) return true;

    final report = alignmentReport(quality, turntable: turntable);
    _log(report);
    if (quality.level == AlignmentLevel.poor) {
      view.alignmentNote = "";
      view.alignmentLimited = false;
      _fail("camera alignment", report);
      return false;
    }
    view.alignmentNote = report;
    view.alignmentLimited = quality.level == AlignmentLevel.limited;
    view.setState(() {});
    return true;
  }

  /// Shows [status] and starts timing it. The same text again does not start over.
  void _setStatus(String status) {
    if (_steps.label == status) {
      view.status = status;
      view.setState(() {});
      return;
    }
    _recordStep();
    _steps.start(status);
    view.status = status;
    view.denseProgress = null;
    view.setState(() {});
  }

  /// Writes the open step's duration into the list under the status, and the job log.
  void _recordStep() {
    final line = _steps.finish();
    if (line == null || view == null) return;
    view.stepTimes = List<String>.from(_steps.lines);
    _jobLog?.write(line);
  }

  void _succeed() {
    _recordStep();
    view.denseProgress = null;
    view.splatProgress = null;
    view.splatCount = null;
    view.status = "Done · ${formatElapsed(_steps.elapsed)}";
    _jobLog?.write(view.status);
    view.setState(() {});
  }

  Future<String?> _prepareOpenMvsMasks(String colmap, String outputPath) async {
    final temp = Directory(path.join(outputPath, "temp"));
    final names = photoNamesIn(path.join(temp.path, "dense", "images"));
    if (names.isEmpty) {
      _fail("dense point cloud", "no undistorted photos for the masks");
      return null;
    }
    final masks = Directory(path.join(temp.path, openMvsMasksFolderName));
    const validationFile = '.foreground-checked';
    if (File(path.join(masks.path, validationFile)).existsSync() &&
        names.every((name) {
          final stat = File(path.join(masks.path, openMvsMaskName(name)))
              .statSync();
          return stat.type == FileSystemEntityType.file && stat.size > 0;
        })) {
      return masks.path;
    }
    final staging = await temp.createTemp("openmvs-masks-");
    try {
      final input = await Directory(path.join(staging.path, "input")).create();
      final undistorted = await Directory(
        path.join(staging.path, "undistorted"),
      ).create();
      final prepared = await Directory(path.join(staging.path, "prepared"))
          .create();
      for (final name in names) {
        final mask = File(
          path.join(temp.path, "image_masks", colmapMaskName(name)),
        );
        if (!await mask.exists() || await mask.length() == 0) {
          _fail("dense point cloud", "a mask is missing for $name");
          return null;
        }
        // COLMAP looks up each mask by the original image name and reads its bytes.
        await mask.copy(path.join(input.path, name));
      }
      final source = path.join(undistorted.path, "images");
      if (!await _runStep(
        "undistorting masks",
        colmap,
        [
          "image_undistorter",
          "--image_path",
          input.path,
          "--input_path",
          path.join(temp.path, "sparse", "0"),
          "--output_path",
          undistorted.path,
          "--output_type",
          "COLMAP",
        ],
        outputs: [for (final name in names) path.join(source, name)],
      )) {
        return null;
      }
      final destination = prepared.path;
      await Isolate.run(() => writeOpenMvsMasks(source, destination, names));
      if (view.stop) return null;
      await File(path.join(destination, validationFile)).create();
      // Older depth maps may come from an unmasked run or all-black masks.
      await for (final entry in temp.list()) {
        if (entry is File && path.extension(entry.path) == ".dmap") {
          await entry.delete();
        }
      }
      if (await masks.exists()) await masks.delete(recursive: true);
      await prepared.rename(masks.path);
      return masks.path;
    } on FileSystemException catch (error) {
      _fail("preparing OpenMVS masks", error.message);
      return null;
    } on FormatException catch (error) {
      _fail("preparing OpenMVS masks", error.message);
      return null;
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  /// The real screen asks. A test view without the question continues.
  Future<bool> _confirmTexture() async {
    try {
      final ask = view.confirmTexture;
      if (ask == null) return true;
      if (ask is Future<bool> Function()) return await ask();
    } on NoSuchMethodError {
      return true;
    }
    return true;
  }

  /// True when [step] is the resume point or comes after it.
  bool _go(String step) {
    if (_job == null || _resumeFrom == null) return false;
    final steps = _job!.steps;
    final start = steps.indexOf(_resumeFrom!);
    final here = steps.indexOf(step);
    return start >= 0 && here >= start;
  }

  /// True when the job file says [step] already finished.
  bool _marked(String step) {
    if (_job == null) return false;
    final steps = _job!.steps;
    final completed = _job!.completed;
    if (completed == null) return false;
    final done = steps.indexOf(completed);
    final here = steps.indexOf(step);
    return done >= 0 && here >= 0 && here <= done;
  }

  /// Records [step] as the last one that finished, and clears a previous failure.
  void _complete(String step) {
    _job = _job!.copyWith(completed: step, clearFailed: true);
    writeJobFileSync(_jobFile!, _job!);
  }

  /// Ends the job with a status naming the step that failed.
  void _fail(String step, String reason) {
    if (_job != null && _jobFile != null && _currentStep != null) {
      _job = _job!.copyWith(failed: _currentStep);
      writeJobFileSync(_jobFile!, _job!);
    }
    _recordStep();
    view.denseProgress = null;
    final message = "Failed at $step: $reason";
    view.status = message;
    // The status line is gone once the window closes, so the file keeps it too.
    _jobLog?.write(message);
    _jobLog?.flush();
    view.setState(() {});
  }

  /// Runs one program of the pipeline, then checks that it exited cleanly and
  /// wrote every file in [outputs]. Returns false when it did not, after
  /// showing what failed, or when the user pressed Stop meanwhile. [failure]
  /// says in plain words what an error exit or a missing file means for this
  /// step; the exit code is added to it.
  Future<bool> _runStep(
    String step,
    String command,
    List<String> arguments, {
    String? tool,
    List<String> outputs = const [],
    String? failure,
    String? workingFolder,
    String? Function(String line)? logLine,
    String? Function()? explainFailure,
  }) async {
    final name = tool ?? _toolName(command, arguments);
    final code = await runCommand(
      command,
      arguments,
      workingFolder: workingFolder,
      logLine: logLine,
    );
    if (view.stop) return false;

    if (code == null) {
      _fail(step, "$name could not be started");
      return false;
    }
    // Dart reports a program killed by a signal as minus the signal number.
    if (code < 0 && !Platform.isWindows) {
      _fail(step, "$name crashed (signal ${-code})");
      return false;
    }
    if (code != 0) {
      final exited = "$name exited with code $code";
      final explained = explainFailure?.call();
      _fail(
        step,
        explained != null
            ? "$explained ($exited)"
            : failure == null
            ? exited
            : "$failure ($exited)",
      );
      return false;
    }
    for (final output in outputs) {
      if (FileSystemEntity.typeSync(output) == FileSystemEntityType.notFound) {
        _fail(step, failure ?? "$name did not write ${path.basename(output)}");
        return false;
      }
    }
    return true;
  }

  // "COLMAP global_mapper", "DensifyPointCloud", "texrecon".
  static String _toolName(String command, List<String> arguments) {
    final name = path.basenameWithoutExtension(command);
    return name.toLowerCase() == "colmap" && arguments.isNotEmpty
        ? "COLMAP ${arguments.first}"
        : name;
  }

  // Also called when the window closes or the app is terminated: helper
  // programs keep running after the app is gone unless they are killed here.
  void killRunningProcesses() {
    // A quit kills the process from here and then exits, so the buffer has to
    // be on disk before that, not only when the pipeline's finally runs.
    _jobLog?.flush();
    for (final process in runningProcesses) {
      process.kill(ProcessSignal.sigkill);
    }
    runningProcesses.clear();
  }

  stop(dynamic view) {
    killRunningProcesses();
    _recordStep();
    view.denseProgress = null;
    view.splatProgress = null;
    view.alignmentNote = "";
    view.alignmentLimited = false;
    view.stop = true;
    view.status = "";
    view.setState(() {});
  }

  downloadWrapper(dynamic view, String computeType) async {
    Navigator.pop(view.context);

    view.isDownloadingDependencies = true;
    view.setState(() {});

    String status = await downloadDependencies(view, computeType);

    if (status != "") {
      showAlert(
        view.colorScheme,
        view.context,
        "Dependecy Download Failed:\n $status",
        [
          TextButton(
            onPressed: () async {
              Navigator.pop(view.context);
              downloadWrapper(view, computeType);
            },
            child: Text(
              "Retry",
              style: TextStyle(color: HexColor("#ebdbb2"), fontSize: 18),
            ),
          ),
        ],
      );
    }

    gpu_cpu_type = computeType;
    if (computeType == "cpu") {
      view.useGpu = false;
      view.setState(() {});
    }

    if (Platform.isWindows) {
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      prefs.setString("gpu_cpu_type", computeType);
    }

    view.isDownloadingDependencies = false;
    view.setState(() {});
  }

  dependencyAlert(dynamic view, String title) {
    showAlert(view.colorScheme, view.context, title, [
      Platform.isLinux
          ? Container()
          : TextButton(
              onPressed: () {
                downloadWrapper(view, "cuda");
              },
              child: Text(
                "Yes (CUDA / NVIDIA)",
                style: TextStyle(color: HexColor("#ebdbb2"), fontSize: 18),
              ),
            ),
      TextButton(
        onPressed: () {
          downloadWrapper(view, "cpu");
        },
        child: Text(
          "Yes${Platform.isLinux ? "" : " (CPU Only)"}",
          style: TextStyle(color: HexColor("#ebdbb2"), fontSize: 18),
        ),
      ),
      TextButton(
        onPressed: () async {
          showAlert(
            view.colorScheme,
            view.context,
            "AMD GPU Support is Beta, if something does not work, please don't hesitate to open an issue on Github",
            [
              TextButton(
                onPressed: () {
                  Navigator.pop(view.context);

                  downloadWrapper(view, "amd");
                },
                child: Text(
                  "Understood",
                  style: TextStyle(color: HexColor("#ebdbb2"), fontSize: 18),
                ),
              ),
            ],
          );
        },
        child: Text(
          "Yes${Platform.isLinux ? "" : " (HIP / AMD)"}",
          style: TextStyle(color: HexColor("#ebdbb2"), fontSize: 18),
        ),
      ),
    ]);
  }

  checkDependencies(dynamic view) async {
    final directory = (await getApplicationSupportDirectory()).path;

    print("Directory: $directory");

    bool hasAllDependencies = false;
    String? macOSMissingTools;
    if (Platform.isWindows) {
      bool hasColmap = await Directory(path.join(directory, "colmap")).exists();
      bool hasOpenMVS = await Directory(
        path.join(directory, "openMVS"),
      ).exists();
      bool hasTexRecon = await File(
        path.join(directory, "texrecon", "texrecon.exe"),
      ).exists();
      bool hasResizeImages = await File(
        path.join(directory, "resizeImages.exe"),
      ).exists();
      bool hasDecimateMesh = await File(
        path.join(directory, "decimateMesh.exe"),
      ).exists();
      bool hasTextureMesh = await File(
        path.join(directory, "textureMesh.exe"),
      ).exists();
      bool hasPoissonRecon = await File(
        path.join(directory, "PoissonRecon.exe"),
      ).exists();
      bool hasSurfaceTrimmer = await File(
        path.join(directory, "SurfaceTrimmer.exe"),
      ).exists();
      bool fastDownscaler = await File(
        path.join(directory, "fast_downscaler", "fast_downscaler.exe"),
      ).exists();
      bool hasBrush = await File(
        path.join(directory, "brush", "brush_app.exe"),
      ).exists();

      hasAllDependencies =
          hasColmap &&
          hasOpenMVS &&
          hasTexRecon &&
          hasResizeImages &&
          hasDecimateMesh &&
          hasTextureMesh &&
          hasPoissonRecon &&
          hasSurfaceTrimmer &&
          hasBrush &&
          fastDownscaler;
    } else if (Platform.isLinux) {
      hasAllDependencies = true;
    } else if (Platform.isMacOS) {
      // There is no download for macOS; the helper programs are built locally.
      final locations = _toolLocations();
      final directory = selectToolDirectory(
        locations,
        requiredTools: _macOSTools,
        exists: pathExists,
      );
      hasAllDependencies = _macOSTools.every(
        (tool) => pathExists(path.join(directory, tool)),
      );
      if (!hasAllDependencies) {
        macOSMissingTools = describeMissingTools(
          locations: locations,
          tools: _macOSTools,
          exists: pathExists,
        );
      }
    }

    if ((await SharedPreferences.getInstance()).getString("did_download") ==
        "V1") {
      hasAllDependencies = true;
    }

    if (!hasAllDependencies) {
      if (Platform.isMacOS) {
        missingToolsAlert(view, macOSMissingTools!);
      } else {
        dependencyAlert(
          view,
          "Some dependencies are missing, download them now?",
        );
      }
    }
    return hasAllDependencies;
  }

  missingToolsAlert(dynamic view, String message) {
    showAlert(
      view.colorScheme,
      view.context,
      "Some helper programs are missing",
      [
        TextButton(
          onPressed: () {
            Navigator.pop(view.context);
          },
          child: Text("Ok", style: TextStyle(color: HexColor("#ebdbb2"))),
        ),
      ],
      desc: message,
    );
  }

  downloadDependencies(dynamic view, String computeType) async {
    final directory = (await getApplicationSupportDirectory()).path;

    dev.log("Directory: $directory");

    if (Platform.isWindows) {
      if (!directory.contains('simple_photogrammetry_gui')) {
        return 'Path $directory does not contain simple_photogrammetry_gui';
      } else {
        final Directory _directory = Directory(directory);

        if (await _directory.exists()) {
          try {
            await _directory.delete(recursive: true);
          } catch (e) {
            return e.toString();
          }
        }

        await _directory.create(recursive: true);
      }

      try {
        if (computeType != "amd") {
          await downloadResource(
            "https://github.com/colmap/colmap/releases/download/4.0.4/${computeType == "cuda" ? "colmap-x64-windows-cuda.zip" : "colmap-x64-windows-nocuda.zip"}",
            "colmap.zip",
            (line) {
              view.logs = "Colmap $line\n${view.logs}";
              view.setState(() {});
            },
          );
        }

        await downloadResource(
          "https://github.com/ArthurBrussee/brush/releases/download/v0.3.0/brush-app-x86_64-pc-windows-msvc.zip",
          "brush.zip",
          (line) {
            view.logs = "Brush $line\n${view.logs}";
            view.setState(() {});
          },
        );

        view.logs = "Extracting...\n${view.logs}";
        view.setState(() {});

        if (computeType != "amd") {
          await extractZip("colmap.zip", path.join(directory, "colmap"));
        } else {
          await extractZip("colmap_amd.zip", path.join(directory, "colmap"));
        }

        await extractZip("brush.zip", path.join(directory, "brush"));

        await extractZip("decimateMesh.zip", directory);

        await extractZip("resizeImages.zip", directory);

        await extractZip("textureMesh.zip", directory);

        await extractZip("texrecon.zip", directory);

        await extractZip("PoissonRecon.zip", directory);

        await extractZip("fast_downscaler.zip", directory);

        if (computeType != "amd") {
          await renameDirectory(
            path.join(
              directory,
              "colmap",
              computeType == "cuda"
                  ? 'colmap-x64-windows-cuda'
                  : 'colmap-x64-windows-nocuda',
            ),
            path.join(directory, "colmap", "colmap"),
          );
        }

        await renameFile(
          computeType == "cuda"
              ? 'openmvs_cuda.zip'
              : (computeType == "amd"
                    ? "openmvs_amd.zip"
                    : 'openmvs_no_cuda.zip'),
          "openmvs.zip",
        );

        await extractZip("openmvs.zip", path.join(directory, "openMVS"));
      } catch (e, stackTrace) {
        view.logs = "Error Donwloading: $e\n$stackTrace\n${view.logs}";
        view.setState(() {});
        dev.log("Error Donwloading: $e\n$stackTrace");
        return e.toString();
      }

      (await SharedPreferences.getInstance()).setString("did_download", "V1");
    }
    return "";
  }

  permissionErrorAlert(dynamic view) {
    showAlert(
      view.colorScheme,
      view.context,
      "Permission Error - Permission Denied",
      [
        TextButton(
          onPressed: () {
            Navigator.pop(view.context);
          },
          child: Text("Ok", style: TextStyle(color: HexColor("#ebdbb2"))),
        ),
      ],
    );
  }
}
