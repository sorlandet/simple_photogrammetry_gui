import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/src/widgets/framework.dart';
import 'package:flutter/src/widgets/placeholder.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:file_picker/file_picker.dart';
import 'package:roundcheckbox/roundcheckbox.dart';
import 'package:simple_photogrammetry_gui/TitleBar/TitleBar.dart';
import 'package:path_provider/path_provider.dart';
import 'package:simple_photogrammetry_gui/projects/new_project.dart';
import 'package:simple_photogrammetry_gui/projects/project_actions.dart';
import 'package:simple_photogrammetry_gui/projects/project_dialogs.dart';
import 'package:simple_photogrammetry_gui/projects/video_dialog.dart';
import 'package:simple_photogrammetry_gui/projects/project_library.dart';
import 'package:simple_photogrammetry_gui/projects/project_list.dart';
import 'package:simple_photogrammetry_gui/projects/project_stage_view.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
import 'package:simple_photogrammetry_gui/projects/scene_view.dart';
import 'package:simple_photogrammetry_gui/scanningScreen/job_resume_dialog.dart';
import 'package:simple_photogrammetry_gui/scanningScreen/photo_check_dialog.dart';
import 'package:simple_photogrammetry_gui/scanningScreen/result_actions.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';
import 'package:simple_photogrammetry_gui/utils/photo_check.dart';
import 'package:simple_photogrammetry_gui/about/about_dialog.dart';
import 'package:simple_photogrammetry_gui/about/tool_versions.dart';
import 'package:simple_photogrammetry_gui/settings/settings_dialog.dart';
import 'package:simple_photogrammetry_gui/main.dart';
import 'package:simple_photogrammetry_gui/runCommand.dart';
import 'package:simple_photogrammetry_gui/utils/brush_progress.dart';
import 'package:simple_photogrammetry_gui/utils/dense_progress.dart';
import 'package:simple_photogrammetry_gui/utils/result_files.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_masks.dart';
import 'package:simple_photogrammetry_gui/utils/video_frames.dart';
import 'package:simple_photogrammetry_gui/utils/scene_viewer.dart';
import 'package:simple_photogrammetry_gui/utils/checkForUpdate.dart';
import 'package:simple_photogrammetry_gui/utils/getMemoryUsage.dart';
import 'package:simple_photogrammetry_gui/utils/hardware_info.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:path/path.dart' as path;
import 'package:window_manager/window_manager.dart';

class ScanningScreenView extends StatefulWidget {
  late var model;

  ScanningScreenView(this.model, {super.key});

  @override
  State<ScanningScreenView> createState() => _ScanningScreenViewState();
}

class _ScanningScreenViewState extends State<ScanningScreenView>
    with WindowListener, TickerProviderStateMixin {
  String imageFolder = "";
  String outputFolder = "";
  String projectDescription = "";

  /// The project whose job is in progress. Null when nothing is running.
  String? busyFolder;
  late ColorScheme colorScheme;

  bool isDownloadingDependencies = false;
  bool useGpu = gpu_cpu_type == "cpu" ? false : true;
  bool stop = false;
  bool reconstructAndTextureMesh = false;

  String status = "";
  bool _checkingPhotos = false;

  // Stays on screen after alignment, while later steps replace [status].
  String alignmentNote = "";
  bool alignmentLimited = false;

  bool hasAllDependencies = false;

  bool photogrammetry_or_splat = false;

  String logs = "";

  BrushProgress? splatProgress;
  int? splatCount;

  /// Depth-map progress while OpenMVS densifies. Null outside that step.
  DenseProgress? denseProgress;

  /// "7/10 Densifying Point Cloud · 4 min 5 s", one line per finished step.
  List<String> stepTimes = [];

  String hardwareInfo = "";

  /// Output folders shown in the list, most recently opened first.
  List<String> projects = [];
  bool _refreshingProjects = false;

  /// Quality passed to Start. 2 is Low, 1 is Medium, 0 is High.
  int qualityLevel = 1;

  /// The stage tab the user picked. Null follows the step that is running.
  int? chosenTab;

  TabController? _tabs;
  bool _applyingTab = false;

  // String freeMem = "Waiting";

  @override
  void initState() {
    // TODO: implement initState
    super.initState();
    _loadProjects();

    // Isolate.spawn(widget.model.ramUsageWatcher, 0);

    // Timer.periodic(Duration(milliseconds: 500),(_) async {
    //   freeMem = (await getFreeMemory()).toString();
    //   setState(() {

    //   });
    // });

    checkForUpdates(currentVersionTag).then((newVersion) {
      if (newVersion != null) {
        var alert = AlertDialog(
          backgroundColor: HexColor("#282828"),
          title: Text(
            "A New Version is Available",
            style: TextStyle(color: HexColor("#ebdbb2")),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              linkWidget(
                "Download Here: https://github.com/edin45/simple_photogrammetry_gui/releases/latest",
                "https://github.com/edin45/simple_photogrammetry_gui/releases/latest",
              ),
              // linkWidget("2. OpenMVS", "https://github.com/cdcseacave/openMVS"),
              // linkWidget("3. mvs-texturing", "https://github.com/nmoehrle/mvs-texturing"),
              // linkWidget("4. pymeshlab", "https://github.com/cnr-isti-vclab/PyMeshLab"),
              // linkWidget("5. brush", "https://github.com/ArthurBrussee/brush"),
              // linkWidget("6. PoissonRecon", "https://github.com/mkazhdan/PoissonRecon"),
              Padding(padding: EdgeInsets.all(8)),
              TextButton(
                onPressed: () async {
                  Navigator.pop(context);

                  // photogrammetry_or_splat = true;

                  // setState(() {});
                },
                child: Text(
                  "Later",
                  style: TextStyle(color: HexColor("#ebdbb2"), fontSize: 18),
                ),
              ),
            ],
          ),
        );
        showDialog(context: context, builder: (_) => alert);
      }
    });

    asyncTasks() async {
      hasAllDependencies = await widget.model.checkDependencies(this);
      setState(() {});
    }

    asyncTasks();

    describeHardware(gpu_cpu_type).then((info) {
      if (!mounted) return;
      hardwareInfo = info;
      setState(() {});
    });

    // Closing the window must also stop COLMAP, OpenMVS or Brush if one is running.
    windowManager.addListener(this);
    windowManager.setPreventClose(true);
  }

  @override
  void dispose() {
    _tabs?.dispose();
    windowManager.removeListener(this);
    super.dispose();
  }

  Future<void> _loadProjects() async {
    if (_refreshingProjects) return;
    setState(() => _refreshingProjects = true);
    try {
      final folders = await loadProjectFolders();
      if (mounted) setState(() => projects = folders);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Could not refresh projects.')),
        );
      }
    } finally {
      if (mounted) setState(() => _refreshingProjects = false);
    }
  }

  Future<void> _openProjectFolder() async {
    if (!(Platform.isWindows || Platform.isMacOS || await checkZenity())) {
      _missingZenity();
      return;
    }
    final directoryPath = await getDirectoryPath();
    if (directoryPath == null || !mounted) return;
    await _selectProject(directoryPath);
  }

  Future<void> _newProject() async {
    if (!(Platform.isWindows || Platform.isMacOS || await checkZenity())) {
      _missingZenity();
      return;
    }
    final request = await showNewProjectDialog(context);
    if (request == null || !mounted) return;
    final name = projectNameFromText(request.name);
    if (name.isEmpty) {
      _needFolder('Enter a project name');
      return;
    }
    final Directory documents;
    try {
      documents = await getApplicationDocumentsDirectory();
    } on MissingPlatformDirectoryException {
      if (!mounted) return;
      _needFolder('The Documents folder is unavailable');
      return;
    }
    final projectPath = path.join(documents.path, projectsFolderName, name);
    if (Directory(projectPath).existsSync()) {
      _needFolder('$name is already used');
      return;
    }
    final source = await getDirectoryPath(
      confirmButtonText: 'Choose photos',
      canCreateDirectories: false,
    );
    if (source == null || !mounted) return;
    final created = await createProjectDirectory(projectPath);
    await writeProjectDescription(created, request.description.trim());
    final imported = await importImagesIntoProject(source, created);
    if (imported == 0) {
      await Directory(created).delete(recursive: true);
      if (!mounted) return;
      _needFolder('No photos found');
      return;
    }
    final images = importedImagesPath(created);
    await writeSourceFolder(created, images);
    if (!mounted) return;
    await _selectProject(created, images: images);
  }

  bool get _jobRunning =>
      status != "" && !jobIsDone(status) && !status.contains("Failed");

  Future<void> _selectVideo() async {
    if (_jobRunning || _checkingPhotos) return;
    if (!(Platform.isWindows || Platform.isMacOS || await checkZenity())) {
      _missingZenity();
      return;
    }
    final request = await showVideoDialog(context);
    if (request == null || !mounted) return;
    final name = projectNameFromText(request.name);
    if (name.isEmpty) {
      _needFolder('Enter a project name');
      return;
    }
    final Directory documents;
    try {
      documents = await getApplicationDocumentsDirectory();
    } on MissingPlatformDirectoryException {
      if (!mounted) return;
      _needFolder('The Documents folder is unavailable');
      return;
    }
    final projectPath = path.join(documents.path, projectsFolderName, name);
    if (Directory(projectPath).existsSync()) {
      _needFolder('$name is already used');
      return;
    }
    final chosen = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Video',
          extensions: ['mp4', 'mov'],
          uniformTypeIdentifiers: [
            'public.mpeg-4',
            'com.apple.quicktime-movie',
          ],
        ),
      ],
    );
    if (chosen == null || !mounted) return;
    if (!isVideoName(chosen.path)) {
      _needFolder('Choose an .mp4 or .mov video');
      return;
    }
    String? tools;
    try {
      final directory = widget.model.toolDirectory;
      if (directory is String && directory.isNotEmpty) tools = directory;
    } catch (_) {
      tools = null;
    }
    final ffmpeg = request.turntable
        ? null
        : findFfmpeg(
            macOS: Platform.isMacOS,
            windows: Platform.isWindows,
            toolDirectory: tools,
            pathVariable: Platform.environment['PATH'],
          ).executable;
    if (!request.turntable && ffmpeg == null) {
      _needFolder(
        missingFfmpegMessage(macOS: Platform.isMacOS, toolDirectory: tools),
      );
      return;
    }
    final created = await createProjectDirectory(projectPath);
    final images = importedImagesPath(created);
    await Directory(images).create(recursive: true);
    await writeProjectDescription(created, path.basename(chosen.path));
    await writeSourceFolder(created, images);
    if (!mounted) return;
    await _selectProject(created, images: images);
    if (!mounted) return;

    final imported = request.turntable
        ? await _keepTurntableDegrees(created, chosen.path, tools)
        : await _importVideoFrames(created, chosen.path, ffmpeg!, request);
    if (!imported || !mounted) return;
    await _beginJob(
      qualityLevel,
      matching: 'sequential_matcher',
      singleCamera: true,
      turntable: request.turntable,
    );
  }

  Future<bool> _importVideoFrames(
    String created,
    String videoPath,
    String ffmpeg,
    VideoFrameRequest request,
  ) async {
    double? duration;
    try {
      duration = await probeVideoDuration(ffmpeg, videoPath);
    } catch (_) {
      duration = null;
    }
    final fps = extractionFps(
      perSecond: request.perSecond,
      framesPerSecond: request.framesPerSecond,
      targetCount: request.targetCount,
      durationSeconds: duration,
    );
    if (fps == null) {
      await _discardEmptyVideoProject(created);
      if (mounted) _needFolder('The video length could not be read');
      return false;
    }
    if (!mounted) return false;
    setState(() {
      stop = false;
      status = extractionStatus();
      busyFolder = created;
    });
    final result = await extractFrames(
      ffmpeg: ffmpeg,
      videoPath: videoPath,
      imagesDirectory: importedImagesPath(created),
      framesPerSecond: fps,
      durationSeconds: duration,
      shouldStop: () => stop,
      register: (process) => widget.model.runningProcesses.add(process),
      unregister: (process) => widget.model.runningProcesses.remove(process),
      onProgress: (fraction, frames) {
        if (!mounted || stop) return;
        setState(() {
          status = extractionStatus(fraction: fraction, frames: frames);
          busyFolder = created;
        });
      },
    );
    if (!mounted) return false;
    setState(() {
      status = '';
      busyFolder = null;
    });
    if (result.stopped) return false;
    if (result.frames == 0) {
      await _discardEmptyVideoProject(created);
      if (mounted) {
        _needFolder(result.error ?? 'No frames were written');
      }
      return false;
    }
    if (result.error != null) {
      _needFolder(result.error!);
      return false;
    }
    return true;
  }

  Future<bool> _keepTurntableDegrees(
    String created,
    String videoPath,
    String? tools,
  ) async {
    var imported = false;
    String? error;
    try {
      final script = findTurntablePosesScript(
        currentDirectory: Directory.current.path,
        toolDirectory: tools,
      );
      final python = findRembgPython(
        windows: Platform.isWindows,
        toolDirectory: tools,
        currentDirectory: Directory.current.path,
        pathVariable: Platform.environment['PATH'],
      );
      final executable = python.executable;
      if (script == null || executable == null) {
        error = script == null
            ? 'The turntable pose script was not found.'
            : missingRembgMessage(python.looked);
        return false;
      }
      setState(() {
        stop = false;
        status = 'Reading the turn…';
        busyFolder = created;
      });
      final videoArguments = [script, '--video', videoPath];
      final run = await _runTurntableVideo(executable, [
        ...videoArguments,
        '--analyze',
      ]);
      if (!mounted || stop) return false;
      final analysis = parseTurnAnalysis(run.stdout as String);
      if (run.exitCode != 0 || analysis == null) {
        error = _turntableVideoError(
          run,
          'The turn of the disk could not be read.',
        );
        return false;
      }
      if (analysis.periodSeconds == null) {
        error =
            'No full revolution was detected (about ${analysis.turnDegrees.toStringAsFixed(0)}°).';
        return false;
      }
      if (analysis.selections.isEmpty) {
        error = 'The video has too few distinct frames per revolution.';
        return false;
      }
      setState(() {
        status = '';
        busyFolder = null;
      });
      final step = await showTurntableDegreeDialog(context, analysis: analysis);
      final indexes = analysis.selections[step];
      if (!mounted || indexes == null) return false;
      setState(() {
        status = 'Saving ${indexes.length} photos…';
        busyFolder = created;
      });
      final export = await _runTurntableVideo(executable, [
        ...videoArguments,
        '--frames',
        indexes.join(','),
        '--output',
        importedImagesPath(created),
      ]);
      if (!mounted || stop) return false;
      if (export.exitCode != 0) {
        error = _turntableVideoError(
          export,
          'The selected video frames could not be saved.',
        );
        return false;
      }
      await File(path.join(created, turntableCaptureFileName)).writeAsString(
        jsonEncode({
          'angles_degrees': [
            for (final index in indexes) analysis.frameAnglesDegrees[index],
          ],
          'tilt_degrees': analysis.tiltDegrees,
          'roll_degrees': analysis.rollDegrees,
        }),
      );
      imported = true;
      return true;
    } on ProcessException catch (failure) {
      error = failure.message;
      return false;
    } on FileSystemException catch (failure) {
      error = failure.message;
      return false;
    } finally {
      if (mounted) {
        setState(() {
          status = '';
          busyFolder = null;
        });
      }
      if (!imported) await _discardEmptyVideoProject(created);
      if (mounted && error != null) _needFolder(error);
    }
  }

  Future<ProcessResult> _runTurntableVideo(
    String executable,
    List<String> arguments,
  ) async {
    final process = await Process.start(executable, arguments);
    widget.model.runningProcesses.add(process);
    if (stop || !mounted) process.kill();
    try {
      final stdout = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      final stderr = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      return ProcessResult(
        process.pid,
        await process.exitCode,
        await stdout,
        await stderr,
      );
    } finally {
      widget.model.runningProcesses.remove(process);
    }
  }

  String _turntableVideoError(ProcessResult result, String fallback) {
    final detail = (result.stderr as String).trim();
    return detail.isEmpty ? fallback : detail;
  }

  /// Removes a video project that never received a frame, so the name can be
  /// used again. A project that already existed is not this path.
  Future<void> _discardEmptyVideoProject(String created) async {
    try {
      final directory = Directory(created);
      if (await directory.exists()) await directory.delete(recursive: true);
    } catch (_) {
      return;
    }
    final remembered = await forgetProjectFolder(created);
    if (!mounted) return;
    setState(() {
      projects = remembered;
      if (path.normalize(outputFolder) == path.normalize(created)) {
        outputFolder = '';
        imageFolder = '';
        projectDescription = '';
        chosenTab = null;
      }
      status = '';
      busyFolder = null;
    });
  }

  Future<void> _selectProject(String folder, {String? images}) async {
    final remembered = await rememberProjectFolder(folder);
    if (!mounted) return;
    final record = readJobFile(File(path.join(folder, jobFileName)));
    final description = readProjectDescription(folder);
    setState(() {
      projects = remembered;
      outputFolder = folder;
      projectDescription = description;
      chosenTab = null;
      if (record != null) {
        imageFolder = record.images;
        photogrammetry_or_splat = record.splat;
        qualityLevel = record.quality;
      } else {
        imageFolder = images ?? readSourceFolder(folder) ?? '';
      }
    });
  }

  @override
  void onWindowClose() async {
    widget.model.killRunningProcesses();
    await windowManager.destroy();
  }

  @override
  Widget build(BuildContext context) {
    bool running =
        status != "" && !jobIsDone(status) && !status.contains("Failed");
    if (!running) busyFolder = null;

    return _withMenu(
      DynamicColorBuilder(
        builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
          colorScheme = darkDynamic ?? const ColorScheme.dark();
          return Scaffold(
            backgroundColor: HexColor("#282828"),
            body: Column(
              children: [
                Column(
                  children: [
                    TitleBar(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Align(
                          alignment: Alignment.topLeft,
                          child: GestureDetector(
                            onTap: _openSettings,
                            child: Container(
                              color: Colors.transparent,
                              child: Padding(
                                padding: const EdgeInsets.all(8.0),
                                child: Icon(
                                  Icons.settings,
                                  color: HexColor("#ebdbb2"),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Align(
                          alignment: Alignment.topRight,
                          child: GestureDetector(
                            onTap: _openAbout,
                            child: Container(
                              color: Colors.transparent,
                              child: Padding(
                                padding: const EdgeInsets.all(8.0),
                                child: Icon(
                                  Icons.info_outline,
                                  color: HexColor("#ebdbb2"),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(width: 260, child: _projectList(running)),
                      Expanded(
                        child: Stack(
                          children: [
                            Column(
                              children: [
                                Expanded(
                                  child: isDownloadingDependencies
                                      ? Center(
                                          child: Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              CircularProgressIndicator(
                                                color: HexColor("#458588"),
                                              ),
                                              Text(
                                                "downloading dependencies...",
                                                style: TextStyle(
                                                  color: HexColor("#ebdbb2"),
                                                ),
                                              ),
                                            ],
                                          ),
                                        )
                                      : outputFolder == ''
                                      ? Center(
                                          child: Text(
                                            'Select a project, or open a folder.',
                                            style: TextStyle(
                                              color: HexColor('#ebdbb2'),
                                              fontSize: 16,
                                            ),
                                          ),
                                        )
                                      : Stack(
                                          children: [
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                top: 8.0,
                                              ),
                                              child: Column(
                                                children: [
                                                  Row(
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .center,
                                                    children: [
                                                      running
                                                          ? const SizedBox.shrink()
                                                          : _jobActions(),
                                                      running
                                                          ? TextButton(
                                                              onPressed: () async {
                                                                widget.model.showAlert(
                                                                  colorScheme,
                                                                  context,
                                                                  "Really Stop?",
                                                                  [
                                                                    TextButton(
                                                                      onPressed: () {
                                                                        Navigator.pop(
                                                                          context,
                                                                        );
                                                                        stop =
                                                                            true;
                                                                        status =
                                                                            "";
                                                                        widget
                                                                            .model
                                                                            .stop(
                                                                              this,
                                                                            );
                                                                        setState(
                                                                          () {},
                                                                        );
                                                                      },
                                                                      child: Text(
                                                                        "Yes",
                                                                        style: TextStyle(
                                                                          color:
                                                                              HexColor(
                                                                                "#ebdbb2",
                                                                              ),
                                                                        ),
                                                                      ),
                                                                    ),
                                                                    TextButton(
                                                                      onPressed: () {
                                                                        setState(
                                                                          () {},
                                                                        );
                                                                      },
                                                                      child: Text(
                                                                        "No",
                                                                        style: TextStyle(
                                                                          color:
                                                                              HexColor(
                                                                                "#ebdbb2",
                                                                              ),
                                                                        ),
                                                                      ),
                                                                    ),
                                                                  ],
                                                                );
                                                              },
                                                              style: ButtonStyle(
                                                                backgroundColor: MaterialStateProperty.resolveWith((
                                                                  states,
                                                                ) {
                                                                  if (states.contains(
                                                                    MaterialState
                                                                        .pressed,
                                                                  )) {
                                                                    return colorScheme
                                                                        .errorContainer;
                                                                  }
                                                                  return colorScheme
                                                                      .error;
                                                                }),
                                                              ),
                                                              child: Text(
                                                                'Stop',
                                                                style: TextStyle(
                                                                  color: colorScheme
                                                                      .onError,
                                                                ),
                                                              ),
                                                            )
                                                          : Container(),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 8),
                                                  Expanded(child: _stagePane()),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                ),

                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    gpu_cpu_type == "cpu"
                                        ? Container(height: 70)
                                        : Padding(
                                            padding: const EdgeInsets.all(20.0),
                                            child: Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.start,
                                              children: [
                                                RoundCheckBox(
                                                  size: 30,
                                                  isChecked: useGpu,
                                                  checkedColor: HexColor(
                                                    "#458588",
                                                  ),
                                                  disabledColor: HexColor(
                                                    "#282828",
                                                  ),
                                                  uncheckedColor: HexColor(
                                                    "#282828",
                                                  ),
                                                  checkedWidget: Icon(
                                                    Icons.check,
                                                    color: HexColor("#282828"),
                                                  ),
                                                  onTap: (selected) {
                                                    useGpu = selected ?? true;
                                                    setState(() {});
                                                  },
                                                ),
                                                const Padding(
                                                  padding: EdgeInsets.all(5),
                                                ),
                                                Text(
                                                  'Use GPU when possible',
                                                  style: TextStyle(
                                                    color: HexColor("#ebdbb2"),
                                                    fontWeight:
                                                        FontWeight.normal,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _openSettings() {
    showSettingsDialog(
      context,
      onRedownload: Platform.isWindows
          ? () {
              Navigator.pop(context);
              widget.model.dependencyAlert(this, "Re-Download Dependencies");
            }
          : null,
    );
  }

  void _openAbout() {
    showAppAboutDialog(
      context,
      toolVersions: detectToolVersions(widget.model.toolDirectory),
      hardware: describeHardware(gpu_cpu_type),
    );
  }

  // On macOS, About, Settings and Quit also live in the menu bar. Quit stops
  // the helper programs first, like closing the window.
  Widget _withMenu(Widget child) {
    if (!Platform.isMacOS) return child;
    return PlatformMenuBar(
      menus: [
        PlatformMenu(
          label: "Simple Photogrammetry",
          menus: [
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(
                  label: "About Simple Photogrammetry",
                  onSelected: _openAbout,
                ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(
                  label: "Settings…",
                  shortcut: const SingleActivator(
                    LogicalKeyboardKey.comma,
                    meta: true,
                  ),
                  onSelected: _openSettings,
                ),
              ],
            ),
            const PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.hide,
                ),
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.hideOtherApplications,
                ),
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.showAllApplications,
                ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(
                  label: "Quit Simple Photogrammetry",
                  shortcut: const SingleActivator(
                    LogicalKeyboardKey.keyQ,
                    meta: true,
                  ),
                  onSelected: () async {
                    widget.model.killRunningProcesses();
                    await windowManager.destroy();
                  },
                ),
              ],
            ),
          ],
        ),
        const PlatformMenu(
          label: "Window",
          menus: [
            PlatformProvidedMenuItem(
              type: PlatformProvidedMenuItemType.minimizeWindow,
            ),
            PlatformProvidedMenuItem(
              type: PlatformProvidedMenuItemType.zoomWindow,
            ),
          ],
        ),
      ],
      child: child,
    );
  }

  linkWidget(String text, String url) {
    return GestureDetector(
      onTap: () async {
        if (!await launchUrl(Uri.parse(url))) {
          throw Exception('Could not launch $url');
        }
      },
      child: Text(
        text,
        style: TextStyle(
          color: HexColor("#ebdbb2"),
          decoration: TextDecoration.underline,
        ),
      ),
    );
  }

  startButtonWidget(
    String text,
    Color buttonColor,
    Color buttonColorPress,
    int qualityLevel,
  ) {
    return TextButton(
      onPressed: _checkingPhotos ? null : () => _beginJob(qualityLevel),
      style: ButtonStyle(
        backgroundColor: MaterialStateProperty.resolveWith((states) {
          if (states.contains(MaterialState.pressed)) {
            return buttonColorPress;
          }
          return buttonColor;
        }),
      ),
      child: Text(
        _checkingPhotos ? 'Checking the photos…' : text,
        style: TextStyle(color: HexColor("#282828")),
      ),
    );
  }

  Widget _projectList(bool running) {
    final selected = outputFolder.isNotEmpty;
    final missing = selected && !Directory(outputFolder).existsSync();
    final busy = running && busyFolder == outputFolder;
    final editable = selected && !busy && !missing;
    return ProjectList(
      folders: projects,
      selected: selected ? outputFolder : null,
      subtitleFor: (folder) => projectSubtitle(
        folder,
        liveStatus: running && folder == busyFolder ? status : null,
      ),
      onSelect: (folder) => _selectProject(folder),
      onNew: _newProject,
      onOpen: _openProjectFolder,
      onRefresh: _loadProjects,
      refreshing: _refreshingProjects,
      onVideo: _selectVideo,
      onRename: editable ? _renameProject : null,
      onRemove: selected && !busy ? _removeProject : null,
      onDelete: editable ? _deleteProject : null,
    );
  }

  bool get _projectBusy {
    final running =
        status != "" && !jobIsDone(status) && !status.contains("Failed");
    return running && busyFolder == outputFolder;
  }

  void _runScanning(
    String images,
    String output,
    int quality,
    bool splat, {
    bool resume = false,
    String? matching,
    bool singleCamera = false,
    bool turntable = false,
  }) {
    busyFolder = output;
    stop = false;
    widget.model.scanningProcess(
      this,
      images,
      output,
      quality,
      splat,
      resume: resume,
      matching: matching,
      singleCamera: singleCamera,
      turntable: turntable,
    );
  }

  Future<void> _renameProject() async {
    if (outputFolder.isEmpty || _projectBusy) return;
    final requested = await showRenameProjectDialog(
      context,
      path.basename(outputFolder),
    );
    if (requested == null || !mounted) return;
    final String destination;
    try {
      destination = renamedProjectPath(
        projectPath: outputFolder,
        requestedName: requested,
        exists: (candidate) => Directory(candidate).existsSync(),
      );
    } on ProjectNameTaken catch (error) {
      if (!mounted) return;
      _needFolder('${error.name} is already used');
      return;
    }
    if (destination == outputFolder) return;
    final from = outputFolder;
    try {
      await Directory(from).rename(destination);
    } catch (_) {
      if (!mounted) return;
      _needFolder('The project could not be renamed');
      return;
    }
    final remembered = await replaceProjectFolder(from, destination);
    if (!mounted) return;
    setState(() {
      projects = remembered;
      outputFolder = destination;
    });
  }

  Future<void> _removeProject() async {
    if (outputFolder.isEmpty || _projectBusy) return;
    final folder = outputFolder;
    final remembered = await forgetProjectFolder(folder);
    if (!mounted) return;
    setState(() {
      projects = remembered;
      if (outputFolder == folder) {
        outputFolder = '';
        imageFolder = '';
        projectDescription = '';
        chosenTab = null;
      }
    });
  }

  Future<void> _deleteProject() async {
    if (outputFolder.isEmpty || _projectBusy) return;
    final folder = outputFolder;
    final photos = imageFolder;
    final imported =
        photos.isNotEmpty &&
        path.normalize(photos) == path.normalize(importedImagesPath(folder));
    final confirmed = await showDeleteProjectDialog(
      context,
      folder,
      importedPhotos: imported,
    );
    if (!confirmed || !mounted) return;
    try {
      await deleteProjectDirectory(
        folder,
        photoFolder: photos.isEmpty ? null : photos,
      );
    } on ProjectDeleteRefused {
      if (!mounted) return;
      _needFolder('The photo folder is kept');
      return;
    }
    if (!mounted) return;
    await _removeProject();
  }

  Widget _projectSettings() {
    final cream = HexColor('#ebdbb2');
    final muted = HexColor('#bdae93');
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      children: [
        _modeToggle(),
        if (hardwareInfo != '')
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              hardwareInfo,
              textAlign: TextAlign.center,
              style: TextStyle(color: HexColor('#a89984'), fontSize: 13),
            ),
          ),
        if (projectDescription.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            projectDescription,
            textAlign: TextAlign.center,
            style: TextStyle(color: muted, fontSize: 13),
          ),
        ],
        if (imageFolder.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            imageFolder,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(color: cream, fontWeight: FontWeight.w200),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          outputFolder,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(color: cream, fontWeight: FontWeight.w200),
        ),
        const SizedBox(height: 16),
        _qualityChoice(),
      ],
    );
  }

  Widget _modeToggle() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _modeButton(
          label: 'Photogrammetry',
          selected: !photogrammetry_or_splat,
          left: true,
          onTap: () => setState(() => photogrammetry_or_splat = false),
        ),
        _modeButton(
          label: 'Gaussian Splatting',
          selected: photogrammetry_or_splat,
          left: false,
          onTap: _chooseSplat,
        ),
      ],
    );
  }

  Widget _modeButton({
    required String label,
    required bool selected,
    required bool left,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 80),
        decoration: BoxDecoration(
          color: selected ? HexColor('#458588') : HexColor('#928374'),
          borderRadius: BorderRadius.only(
            topLeft: left ? const Radius.circular(10) : Radius.zero,
            bottomLeft: left ? const Radius.circular(10) : Radius.zero,
            topRight: left ? Radius.zero : const Radius.circular(10),
            bottomRight: left ? Radius.zero : const Radius.circular(10),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(label, style: TextStyle(color: HexColor('#282828'))),
        ),
      ),
    );
  }

  void _chooseSplat() {
    // On macOS Brush trains on the GPU through Metal, whichever mode COLMAP runs in.
    if (gpu_cpu_type == 'cpu' && !Platform.isMacOS) {
      showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          backgroundColor: HexColor('#282828'),
          title: Text(
            'Gaussian Splatting is unavailable in the CPU-Only Version - however it may work on AMD Gpus',
            style: TextStyle(color: HexColor('#ebdbb2')),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  setState(() => photogrammetry_or_splat = true);
                },
                child: Text(
                  'Continue',
                  style: TextStyle(color: HexColor('#ebdbb2'), fontSize: 18),
                ),
              ),
            ],
          ),
        ),
      );
      return;
    }
    setState(() => photogrammetry_or_splat = true);
  }

  Widget _jobActions() {
    final pending = resumableJobAt(outputFolder);
    final hasJob = File(path.join(outputFolder, jobFileName)).existsSync();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            startButtonWidget(
              'Start',
              HexColor('#458588'),
              HexColor('#83a598'),
              qualityLevel,
            ),
            if (pending != null) ...[
              const SizedBox(width: 8),
              _actionButton(
                nextJobStep(outputFolder, pending) == jobTexture
                    ? 'Texture the mesh'
                    : resumeActionLabel(pending),
                () {
                  _beginJob(pending.quality, resume: true);
                },
              ),
            ],
            if (hasJob) ...[
              const SizedBox(width: 8),
              _actionButton('Start over', _startOver),
            ],
          ],
        ),
        if (_masksReady())
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _actionButton('Rebuild after masks', _rebuildAfterMasks),
          ),
      ],
    );
  }

  bool _masksReady() {
    if (outputFolder == '') return false;
    final record = readJobFile(File(path.join(outputFolder, jobFileName)));
    if (record == null || !record.turntable) return false;
    return masksCoverPhotos(
      path.join(outputFolder, 'temp', 'images_scaled'),
      maskDirectory(outputFolder),
    );
  }

  /// Shown when the mesh is finished and texturing has not started.
  Future<bool> confirmTexture() => showMeshTextureDialog(context);

  Future<void> _rebuildAfterMasks() async {
    if (outputFolder == '' || !_masksReady()) return;
    final saved = readJobFile(File(path.join(outputFolder, jobFileName)));
    if (saved == null) return;
    await rewindAfterMasks(outputFolder);
    if (!mounted) return;
    await _beginJob(saved.quality, resume: true);
  }

  Widget _qualityChoice() {
    const choices = [(0, 'High'), (1, 'Medium'), (2, 'Low')];
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final (level, label) in choices)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: TextButton(
              onPressed: () => setState(() => qualityLevel = level),
              style: TextButton.styleFrom(
                backgroundColor: qualityLevel == level
                    ? HexColor('#458588')
                    : HexColor('#928374'),
              ),
              child: Text(label, style: TextStyle(color: HexColor('#282828'))),
            ),
          ),
      ],
    );
  }

  Widget _actionButton(String label, VoidCallback onPressed) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(backgroundColor: HexColor('#928374')),
      child: Text(label, style: TextStyle(color: HexColor('#282828'))),
    );
  }

  Widget _stagePane() {
    final record = readJobFile(File(path.join(outputFolder, jobFileName)));
    final splat = photogrammetry_or_splat;
    final turntable = record?.turntable == true;
    final stages = stagesFor(splat: splat, turntable: turntable);
    // A pin belongs to one tab set. The other mode has different panes.
    if (_tabs != null && _tabs!.length != stages.length) chosenTab = null;
    final next = record == null ? null : nextJobStep(outputFolder, record);
    // A mesh that is waiting for texturing opens on the Scene tab.
    final followed = next == jobTexture
        ? stages.indexOf(ProjectStage.scene)
        : followedStageIndex(
            splat: splat,
            turntable: turntable,
            record: record,
            nextStep: next,
          );
    final index = chosenTab == null
        ? followed
        : chosenTab!.clamp(0, stages.length - 1);
    _bindTabs(stages.length, index);
    final stage = stages[index];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TabBar(
          controller: _tabs,
          isScrollable: true,
          labelColor: HexColor('#ebdbb2'),
          unselectedLabelColor: HexColor('#bdae93'),
          indicatorColor: HexColor('#458588'),
          tabs: [for (final item in stages) Tab(text: stageLabel(item))],
        ),
        Expanded(child: _stageBody(stage, record)),
      ],
    );
  }

  Widget _processStatus() {
    final cream = HexColor('#ebdbb2');
    final muted = HexColor('#bdae93');
    final idle = status.isEmpty && logs.isEmpty && stepTimes.isEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (idle)
            Expanded(
              child: Center(
                child: Text(
                  'No job has run yet.',
                  style: TextStyle(color: cream, fontSize: 16),
                ),
              ),
            )
          else ...[
            Text(
              status,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 21, color: cream),
            ),
            if (jobIsDone(status))
              JobResultBar(
                outputFolder: outputFolder,
                splat: photogrammetry_or_splat,
                splatSteps: splat_training_steps,
                operatingSystem: Platform.operatingSystem,
                onError: (error) {
                  widget.model.showAlert(
                    colorScheme,
                    context,
                    'Could not use the result',
                    [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text('Ok', style: TextStyle(color: cream)),
                      ),
                    ],
                    desc: error.toString(),
                  );
                },
              ),
            if (alignmentNote.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  alignmentNote,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    color: alignmentLimited ? HexColor('#fabd2f') : cream,
                  ),
                ),
              ),
            if (_jobRunning) ...[
              const SizedBox(height: 16),
              Center(
                child: SizedBox(
                  width: splatProgress == null && denseProgress == null
                      ? 150
                      : 400,
                  child: LinearProgressIndicator(
                    value:
                        splatProgress?.fraction ??
                        (denseProgress != null && denseProgress!.total > 0
                            ? denseProgress!.fraction
                            : null),
                    backgroundColor: HexColor('#458588'),
                    color: HexColor('#282828'),
                  ),
                ),
              ),
            ],
            if (_jobRunning && splatProgress != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  describeProgress(splatProgress!, splatCount),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cream),
                ),
              ),
            if (_jobRunning && splatProgress == null && denseProgress != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  describeDenseProgress(denseProgress!),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cream),
                ),
              ),
            if (stepTimes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  children: [
                    for (final line in stepTimes)
                      Text(line, style: TextStyle(fontSize: 14, color: muted)),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: HexColor('#393939'),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Scrollbar(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(8),
                    child: SelectableText(
                      logs.isEmpty ? 'No log yet.' : logs,
                      style: TextStyle(color: cream),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _stageBody(ProjectStage stage, JobRecord? record) {
    if (stage == ProjectStage.settings) return _projectSettings();
    if (stage == ProjectStage.status) return _processStatus();
    if (stage == ProjectStage.scene &&
        (texturedMeshReady(outputFolder) ||
            sceneMeshRelative(outputFolder) != null)) {
      return SceneView(key: ValueKey(outputFolder), outputPath: outputFolder);
    }
    return ProjectStageView(
      stage: stage,
      outputPath: outputFolder,
      record: record,
      imageFolder: imageFolder,
    );
  }

  void _bindTabs(int length, int index) {
    final safeIndex = index.clamp(0, length - 1).toInt();
    final current = _tabs;
    if (current == null || current.length != length) {
      final next = TabController(
        length: length,
        vsync: this,
        initialIndex: safeIndex,
      );
      next.addListener(() {
        if (_tabs != next || _applyingTab || next.indexIsChanging) return;
        if (chosenTab == next.index) return;
        setState(() => chosenTab = next.index);
      });
      _tabs = next;
      if (current != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          current.dispose();
        });
      }
      return;
    }
    if (chosenTab == null && current.index != safeIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _tabs != current || chosenTab != null) return;
        if (current.index == safeIndex) return;
        _applyingTab = true;
        current.index = safeIndex;
        _applyingTab = false;
      });
    }
  }

  Future<void> _startOver() async {
    if (outputFolder == '') return;
    final saved = readJobFile(File(path.join(outputFolder, jobFileName)));
    final turntable = saved?.turntable ?? false;
    await clearJobTemporaryFiles(outputFolder);
    if (!mounted) return;
    await _beginJob(
      qualityLevel,
      matching: turntable ? 'sequential_matcher' : null,
      singleCamera: turntable,
      turntable: turntable,
    );
  }

  Future<void> _beginJob(
    int quality, {
    bool resume = false,
    String? matching,
    bool singleCamera = false,
    bool turntable = false,
  }) async {
    if (imageFolder == '') {
      _needFolder('You have to select an image folder');
      return;
    }
    if (outputFolder == '') {
      _needFolder('You have to select an output folder');
      return;
    }
    final remembered = await rememberProjectFolder(outputFolder);
    if (!mounted) return;
    setState(() => projects = remembered);

    if (resume) {
      final pending = readJobFile(File(path.join(outputFolder, jobFileName)));
      if (pending != null) {
        setState(() {
          imageFolder = pending.images;
          photogrammetry_or_splat = pending.splat;
          qualityLevel = pending.quality;
        });
        feature_matching_type = pending.matching;
        sequential_matcher_overlap = pending.overlap;
        meshing_type = pending.meshing;
        splat_training_steps = pending.splatSteps;
        _runScanning(
          pending.images,
          outputFolder,
          pending.quality,
          pending.splat,
          resume: true,
        );
        return;
      }
    }

    final pending = resumableJobAt(outputFolder);
    final next = pending == null ? null : nextJobStep(outputFolder, pending);
    if (pending != null && next != null) {
      final choice = await showJobResumeDialog(context, pending, next);
      if (!mounted || choice == null) return;
      if (choice == JobChoice.startOver) {
        if (pending.turntable) {
          matching = 'sequential_matcher';
          singleCamera = true;
          turntable = true;
        }
        await clearJobTemporaryFiles(outputFolder);
        if (!mounted) return;
      } else {
        setState(() {
          imageFolder = pending.images;
          photogrammetry_or_splat = pending.splat;
        });
        feature_matching_type = pending.matching;
        sequential_matcher_overlap = pending.overlap;
        meshing_type = pending.meshing;
        splat_training_steps = pending.splatSteps;
        _runScanning(
          pending.images,
          outputFolder,
          pending.quality,
          pending.splat,
          resume: true,
        );
        return;
      }
    }
    final accepted = await _confirmPhotos(
      imageFolder,
      keepNearDuplicates: turntable,
    );
    if (!mounted || !accepted) return;
    _runScanning(
      imageFolder,
      outputFolder,
      quality,
      photogrammetry_or_splat,
      matching: matching,
      singleCamera: singleCamera,
      turntable: turntable,
    );
  }

  /// Scans the photo folder before a new run. Resume skips this. Dismissing
  /// the warning leaves the job unstarted.
  Future<bool> _confirmPhotos(
    String folder, {
    bool keepNearDuplicates = false,
  }) async {
    setState(() => _checkingPhotos = true);
    final PhotoCheck report;
    try {
      report = await checkPhotosAway(
        folder,
        keepNearDuplicates: keepNearDuplicates,
      );
    } catch (error, stack) {
      debugPrint('Photo check failed: $error\n$stack');
      if (mounted) {
        setState(() => _checkingPhotos = false);
        _needFolder('The photos could not be checked.');
      }
      return false;
    }
    if (!mounted) return false;
    setState(() => _checkingPhotos = false);
    if (!report.hasWarnings) return true;
    final choice = await showPhotoCheckDialog(
      context,
      report: report,
      imageFolder: folder,
      canLeaveOut: photosLiveInProject(outputFolder, folder),
    );
    if (!mounted || choice == null) return false;
    if (choice == PhotoCheckChoice.leaveOut) {
      final moved = leaveFlaggedPhotos(
        projectPath: outputFolder,
        imageFolder: folder,
        names: report.leaveOut,
      );
      if (!moved) {
        if (mounted) _needFolder('The flagged photos could not be left out');
        return false;
      }
      if (mounted) setState(() {});
    }
    return true;
  }

  void _needFolder(String title) {
    widget.model.showAlert(colorScheme, context, title, [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text('Ok', style: TextStyle(color: HexColor('#ebdbb2'))),
      ),
    ]);
  }

  void _missingZenity() {
    widget.model.showAlert(
      colorScheme,
      context,
      'Missing Dependency',
      [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Ok', style: TextStyle(color: HexColor('#ebdbb2'))),
        ),
      ],
      desc: 'Please install zenity\n\nDebian / Ubuntu: sudo apt-get install zenity\n\nArch: sudo pacman -S zenity',
      height: 150.0,
    );
  }

  checkZenity() async {
    bool hasZenity = true;

    try {
      hasZenity = (await Process.run("which", ["zenity"])).exitCode == 0;
    } catch (e) {
      logs = "$e\n$logs";
      setState(() {});
      hasZenity = false;
    }

    return hasZenity;
  }
}
