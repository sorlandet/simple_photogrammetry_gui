import 'dart:async';
import 'dart:io';
import 'dart:isolate';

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
import 'package:simple_photogrammetry_gui/scanningScreen/job_resume_dialog.dart';
import 'package:simple_photogrammetry_gui/scanningScreen/result_actions.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';
import 'package:simple_photogrammetry_gui/about/about_dialog.dart';
import 'package:simple_photogrammetry_gui/about/tool_versions.dart';
import 'package:simple_photogrammetry_gui/settings/settings_dialog.dart';
import 'package:simple_photogrammetry_gui/main.dart';
import 'package:simple_photogrammetry_gui/runCommand.dart';
import 'package:simple_photogrammetry_gui/utils/brush_progress.dart';
import 'package:simple_photogrammetry_gui/utils/dense_progress.dart';
import 'package:simple_photogrammetry_gui/utils/result_files.dart';
import 'package:simple_photogrammetry_gui/utils/checkForUpdate.dart';
import 'package:simple_photogrammetry_gui/utils/getMemoryUsage.dart';
import 'package:simple_photogrammetry_gui/utils/hardware_info.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:window_manager/window_manager.dart';

class ScanningScreenView extends StatefulWidget {
  late var model;

  ScanningScreenView(this.model, {super.key});

  @override
  State<ScanningScreenView> createState() => _ScanningScreenViewState();
}

class _ScanningScreenViewState extends State<ScanningScreenView>
    with WindowListener {
  String imageFolder = "";
  String outputFolder = "";
  late ColorScheme colorScheme;

  bool isDownloadingDependencies = false;
  bool useGpu = gpu_cpu_type == "cpu" ? false : true;
  bool stop = false;
  bool reconstructAndTextureMesh = false;

  String status = "";

  // Stays on screen after alignment, while later steps replace [status].
  String alignmentNote = "";
  bool alignmentLimited = false;

  bool hasAllDependencies = false;

  bool photogrammetry_or_splat = false;

  String logs = "";

  bool displayLogs = false;

  BrushProgress? splatProgress;
  int? splatCount;

  /// Depth-map progress while OpenMVS densifies. Null outside that step.
  DenseProgress? denseProgress;

  /// "7/10 Densifying Point Cloud · 4 min 5 s", one line per finished step.
  List<String> stepTimes = [];

  String hardwareInfo = "";

  // String freeMem = "Waiting";

  @override
  void initState() {
    // TODO: implement initState
    super.initState();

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
    windowManager.removeListener(this);
    super.dispose();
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

    return _withMenu(
      DynamicColorBuilder(
        builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
          colorScheme = darkDynamic ?? const ColorScheme.dark();
          return Scaffold(
            backgroundColor: HexColor("#282828"),
            body: Stack(
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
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

                    // Text("$freeMem", style: TextStyle(color: Colors.white,fontSize: 20),),
                    isDownloadingDependencies
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                CircularProgressIndicator(
                                  color: HexColor("#458588"),
                                ),
                                Text(
                                  "downloading dependencies...",
                                  style: TextStyle(color: HexColor("#ebdbb2")),
                                ),
                              ],
                            ),
                          )
                        : Stack(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 75.0),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        GestureDetector(
                                          child: AnimatedContainer(
                                            duration: const Duration(
                                              milliseconds: 80,
                                            ),
                                            child: Padding(
                                              padding: const EdgeInsets.all(
                                                12.0,
                                              ),
                                              child: Text(
                                                "Photogrammetry",
                                                style: TextStyle(
                                                  color: HexColor("#282828"),
                                                ),
                                              ),
                                            ),
                                            decoration: BoxDecoration(
                                              color: !photogrammetry_or_splat
                                                  ? HexColor("#458588")
                                                  : HexColor("#928374"),
                                              borderRadius: BorderRadius.only(
                                                topLeft: Radius.circular(10),
                                                bottomLeft: Radius.circular(10),
                                              ),
                                            ),
                                          ),
                                          onTap: () {
                                            photogrammetry_or_splat = false;
                                            setState(() {});
                                          },
                                        ),
                                        GestureDetector(
                                          child: AnimatedContainer(
                                            duration: const Duration(
                                              milliseconds: 80,
                                            ),
                                            child: Padding(
                                              padding: const EdgeInsets.all(
                                                12.0,
                                              ),
                                              child: Text(
                                                "Gaussian Splatting",
                                                style: TextStyle(
                                                  color: HexColor("#282828"),
                                                ),
                                              ),
                                            ),
                                            decoration: BoxDecoration(
                                              color: photogrammetry_or_splat
                                                  ? HexColor("#458588")
                                                  : HexColor("#928374"),
                                              borderRadius: BorderRadius.only(
                                                topRight: Radius.circular(10),
                                                bottomRight: Radius.circular(
                                                  10,
                                                ),
                                              ),
                                            ),
                                          ),
                                          onTap: () {
                                            // On macOS Brush trains on the GPU through Metal,
                                            // whichever mode COLMAP runs in.
                                            if (gpu_cpu_type == "cpu" &&
                                                !Platform.isMacOS) {
                                              var alert = AlertDialog(
                                                backgroundColor: HexColor(
                                                  "#282828",
                                                ),
                                                title: Text(
                                                  "Gaussian Splatting is unavailable in the CPU-Only Version - however it may work on AMD Gpus",
                                                  style: TextStyle(
                                                    color: HexColor("#ebdbb2"),
                                                  ),
                                                ),

                                                content: Column(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    TextButton(
                                                      onPressed: () async {
                                                        Navigator.pop(context);

                                                        photogrammetry_or_splat =
                                                            true;

                                                        setState(() {});
                                                      },
                                                      child: Text(
                                                        "Continue",
                                                        style: TextStyle(
                                                          color: HexColor(
                                                            "#ebdbb2",
                                                          ),
                                                          fontSize: 18,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              );
                                              showDialog(
                                                context: context,
                                                builder: (_) => alert,
                                              );
                                            } else {
                                              photogrammetry_or_splat = true;
                                              setState(() {});
                                            }
                                          },
                                        ),
                                      ],
                                    ),

                                    if (hardwareInfo != "")
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          top: 8.0,
                                        ),
                                        child: Text(
                                          hardwareInfo,
                                          style: TextStyle(
                                            color: HexColor("#a89984"),
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                    const Padding(
                                      padding: EdgeInsets.all(10.0),
                                    ),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          imageFolder == ""
                                              ? "No image folder selected"
                                              : imageFolder,
                                          style: TextStyle(
                                            color: HexColor("#ebdbb2"),
                                            fontWeight: FontWeight.w200,
                                          ),
                                        ),
                                        const Padding(
                                          padding: EdgeInsets.all(10.0),
                                        ),
                                        TextButton(
                                          onPressed: () async {
                                            if (Platform.isWindows ||
                                                Platform.isMacOS ||
                                                await checkZenity()) {
                                              final String? directoryPath =
                                                  await getDirectoryPath();
                                              if (directoryPath == null) {
                                                // Operation was canceled by the user.
                                                // return;
                                              } else {
                                                imageFolder = directoryPath;
                                              }
                                            } else {
                                              widget.model.showAlert(
                                                colorScheme,
                                                context,
                                                "Missing Dependency",
                                                [
                                                  TextButton(
                                                    onPressed: () {
                                                      Navigator.pop(context);
                                                    },
                                                    child: Text(
                                                      "Ok",
                                                      style: TextStyle(
                                                        color: HexColor(
                                                          "#ebdbb2",
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                                desc:
                                                    "Please install zenity\n\nDebian / Ubuntu: sudo apt-get install zenity\n\nArch: sudo pacman -S zenity",
                                                height: 150.0,
                                              );
                                            }
                                            // String? selectedDirectory = await FilePicker.platform.getDirectoryPath();

                                            // if (selectedDirectory == null) {
                                            //   // User canceled the picker
                                            // } else {
                                            //   imageFolder = selectedDirectory;
                                            // }
                                            setState(() {});
                                          },
                                          style: ButtonStyle(
                                            backgroundColor:
                                                MaterialStateProperty.resolveWith(
                                                  (states) {
                                                    if (states.contains(
                                                      MaterialState.pressed,
                                                    )) {
                                                      return HexColor(
                                                        "#83a598",
                                                      );
                                                    }
                                                    return HexColor("#458588");
                                                  },
                                                ),
                                          ),
                                          child: Text(
                                            '${imageFolder == "" ? "Select" : "Change"} Image Folder',
                                            style: TextStyle(
                                              color: HexColor("#282828"),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const Padding(padding: EdgeInsets.all(8)),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          outputFolder == ""
                                              ? "No output folder selected"
                                              : outputFolder,
                                          style: TextStyle(
                                            color: HexColor("#ebdbb2"),
                                            fontWeight: FontWeight.w200,
                                          ),
                                        ),
                                        const Padding(
                                          padding: EdgeInsets.all(10.0),
                                        ),
                                        TextButton(
                                          onPressed: () async {
                                            if (Platform.isWindows ||
                                                Platform.isMacOS ||
                                                await checkZenity()) {
                                              final String? directoryPath =
                                                  await getDirectoryPath();
                                              if (directoryPath == null) {
                                                // Operation was canceled by the user.
                                                // return;
                                              } else {
                                                outputFolder = directoryPath;
                                              }
                                            } else {
                                              widget.model.showAlert(
                                                colorScheme,
                                                context,
                                                "Missing Dependency",
                                                [
                                                  TextButton(
                                                    onPressed: () {
                                                      Navigator.pop(context);
                                                    },
                                                    child: Text(
                                                      "Ok",
                                                      style: TextStyle(
                                                        color: HexColor(
                                                          "#ebdbb2",
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                                desc:
                                                    "Please install zenity\n\nDebian / Ubuntu: sudo apt-get install zenity\n\nArch: sudo pacman -S zenity",
                                                height: 150.0,
                                              );
                                            }

                                            // String? selectedDirectory = await FilePicker.platform.getDirectoryPath();

                                            // if (selectedDirectory == null) {
                                            //   // User canceled the picker
                                            // } else {
                                            //   outputFolder = selectedDirectory;
                                            // }
                                            setState(() {});
                                          },
                                          style: ButtonStyle(
                                            backgroundColor:
                                                MaterialStateProperty.resolveWith(
                                                  (states) {
                                                    if (states.contains(
                                                      MaterialState.pressed,
                                                    )) {
                                                      return HexColor(
                                                        "#83a598",
                                                      );
                                                    }
                                                    return HexColor("#458588");
                                                  },
                                                ),
                                          ),
                                          child: Text(
                                            '${outputFolder == "" ? "Select" : "Change"} Output Folder',
                                            style: TextStyle(
                                              color: HexColor("#282828"),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const Padding(padding: EdgeInsets.all(8)),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        !photogrammetry_or_splat
                                            ? Row(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  running
                                                      ? Container()
                                                      : startButtonWidget(
                                                          "Start - Low Quality",
                                                          HexColor("#98971a"),
                                                          HexColor("#b8bb26"),
                                                          2,
                                                        ),
                                                  const Padding(
                                                    padding: EdgeInsets.all(8),
                                                  ),
                                                  running
                                                      ? Container()
                                                      : startButtonWidget(
                                                          "Start - Medium Quality",
                                                          HexColor("#458588"),
                                                          HexColor("#83a598"),
                                                          1,
                                                        ),
                                                  const Padding(
                                                    padding: EdgeInsets.all(8),
                                                  ),
                                                  running
                                                      ? Container()
                                                      : startButtonWidget(
                                                          "Start - High Quality",
                                                          HexColor("#d79921"),
                                                          HexColor("#fabd2f"),
                                                          0,
                                                        ),
                                                ],
                                              )
                                            : running
                                            ? Container()
                                            : startButtonWidget(
                                                "Start",
                                                HexColor("#458588"),
                                                HexColor("#83a598"),
                                                1,
                                              ),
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
                                                          stop = true;
                                                          status = "";
                                                          widget.model.stop(
                                                            this,
                                                          );
                                                          setState(() {});
                                                        },
                                                        child: Text(
                                                          "Yes",
                                                          style: TextStyle(
                                                            color: HexColor(
                                                              "#ebdbb2",
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                      TextButton(
                                                        onPressed: () {
                                                          setState(() {});
                                                        },
                                                        child: Text(
                                                          "No",
                                                          style: TextStyle(
                                                            color: HexColor(
                                                              "#ebdbb2",
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  );
                                                },
                                                style: ButtonStyle(
                                                  backgroundColor:
                                                      MaterialStateProperty.resolveWith(
                                                        (states) {
                                                          if (states.contains(
                                                            MaterialState
                                                                .pressed,
                                                          )) {
                                                            return colorScheme
                                                                .errorContainer;
                                                          }
                                                          return colorScheme
                                                              .error;
                                                        },
                                                      ),
                                                ),
                                                child: Text(
                                                  'Stop',
                                                  style: TextStyle(
                                                    color: colorScheme.onError,
                                                  ),
                                                ),
                                              )
                                            : Container(),
                                      ],
                                    ),
                                    const Padding(padding: EdgeInsets.all(20)),
                                    Text(
                                      status,
                                      style: TextStyle(
                                        fontSize: 21,
                                        color: HexColor("#ebdbb2"),
                                      ),
                                    ),
                                    if (jobIsDone(status))
                                      JobResultBar(
                                        outputFolder: outputFolder,
                                        splat: photogrammetry_or_splat,
                                        splatSteps: splat_training_steps,
                                        operatingSystem:
                                            Platform.operatingSystem,
                                        onError: (error) {
                                          widget.model.showAlert(
                                            colorScheme,
                                            context,
                                            "Could not use the result",
                                            [
                                              TextButton(
                                                onPressed: () {
                                                  Navigator.pop(context);
                                                },
                                                child: Text(
                                                  "Ok",
                                                  style: TextStyle(
                                                    color: HexColor("#ebdbb2"),
                                                  ),
                                                ),
                                              ),
                                            ],
                                            desc: error.toString(),
                                          );
                                        },
                                      ),
                                    if (alignmentNote.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 8),
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 640,
                                          ),
                                          child: Text(
                                            alignmentNote,
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              fontSize: 16,
                                              color: alignmentLimited
                                                  ? HexColor("#fabd2f")
                                                  : HexColor("#ebdbb2"),
                                            ),
                                          ),
                                        ),
                                      ),
                                    const Padding(padding: EdgeInsets.all(10)),
                                    running
                                        ? Center(
                                            child: SizedBox(
                                              width:
                                                  splatProgress == null &&
                                                      denseProgress == null
                                                  ? 150
                                                  : 400,
                                              child: LinearProgressIndicator(
                                                // Indeterminate until Brush or OpenMVS reports a count.
                                                value:
                                                    splatProgress?.fraction ??
                                                    (denseProgress != null &&
                                                            denseProgress!
                                                                    .total >
                                                                0
                                                        ? denseProgress!
                                                              .fraction
                                                        : null),
                                                backgroundColor: HexColor(
                                                  "#458588",
                                                ),
                                                color: HexColor("#282828"),
                                              ),
                                            ),
                                          )
                                        : Container(),
                                    if (running && splatProgress != null)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          top: 8.0,
                                        ),
                                        child: Text(
                                          describeProgress(
                                            splatProgress!,
                                            splatCount,
                                          ),
                                          style: TextStyle(
                                            color: HexColor("#ebdbb2"),
                                          ),
                                        ),
                                      ),
                                    if (running &&
                                        splatProgress == null &&
                                        denseProgress != null)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          top: 8.0,
                                        ),
                                        child: Text(
                                          describeDenseProgress(denseProgress!),
                                          style: TextStyle(
                                            color: HexColor("#ebdbb2"),
                                          ),
                                        ),
                                      ),
                                    if (stepTimes.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 12),
                                        child: Column(
                                          children: [
                                            for (final line in stepTimes)
                                              Text(
                                                line,
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  color: HexColor("#bdae93"),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        gpu_cpu_type == "cpu"
                            ? Container(height: 70)
                            : Padding(
                                padding: const EdgeInsets.all(20.0),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.start,
                                  children: [
                                    RoundCheckBox(
                                      size: 30,
                                      isChecked: useGpu,
                                      checkedColor: HexColor("#458588"),
                                      disabledColor: HexColor("#282828"),
                                      uncheckedColor: HexColor("#282828"),
                                      checkedWidget: Icon(
                                        Icons.check,
                                        color: HexColor("#282828"),
                                      ),
                                      onTap: (selected) {
                                        useGpu = selected ?? true;
                                        setState(() {});
                                      },
                                    ),
                                    const Padding(padding: EdgeInsets.all(5)),
                                    Text(
                                      'Use GPU when possible',
                                      style: TextStyle(
                                        color: HexColor("#ebdbb2"),
                                        fontWeight: FontWeight.normal,
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                        TextButton(
                          onPressed: () async {
                            displayLogs = !displayLogs;
                            setState(() {});
                          },
                          child: Text(
                            "${displayLogs ? "Hide" : "View"} Logs",
                            style: TextStyle(
                              color: HexColor("#ebdbb2"),
                              fontSize: 16,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),

                Align(
                  alignment: Alignment.bottomCenter,
                  child: displayLogs
                      ? Padding(
                          padding: const EdgeInsets.only(bottom: 6.0),
                          child: Container(
                            height: 160,
                            width: 500,
                            decoration: BoxDecoration(
                              color: HexColor("#393939"),
                              borderRadius: BorderRadius.all(
                                Radius.circular(8),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(5.0),
                              child: SingleChildScrollView(
                                child: Text(
                                  logs,
                                  style: TextStyle(color: HexColor("#ebdbb2")),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          ),
                        )
                      : Container(),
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
      onPressed: () async {
        if (imageFolder == "") {
          widget.model.showAlert(
            colorScheme,
            context,
            "You have to select an image folder",
            [
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                },
                child: Text("Ok", style: TextStyle(color: HexColor("#ebdbb2"))),
              ),
            ],
          );
        } else if (outputFolder == "") {
          widget.model.showAlert(
            colorScheme,
            context,
            "You have to select an output folder",
            [
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                },
                child: Text("Ok", style: TextStyle(color: HexColor("#ebdbb2"))),
              ),
            ],
          );
        } else {
          final pending = resumableJobAt(outputFolder);
          final next = pending == null
              ? null
              : nextJobStep(outputFolder, pending);
          if (pending != null && next != null) {
            final choice = await showJobResumeDialog(context, pending, next);
            if (!mounted || choice == null) return;
            if (choice == JobChoice.startOver) {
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
              stop = false;
              widget.model.scanningProcess(
                this,
                pending.images,
                outputFolder,
                pending.quality,
                pending.splat,
                resume: true,
              );
              return;
            }
          }
          stop = false;
          widget.model.scanningProcess(
            this,
            imageFolder,
            outputFolder,
            qualityLevel,
            photogrammetry_or_splat,
          );
        }
      },
      style: ButtonStyle(
        backgroundColor: MaterialStateProperty.resolveWith((states) {
          if (states.contains(MaterialState.pressed)) {
            return buttonColorPress;
          }
          return buttonColor;
        }),
      ),
      child: Text(
        // hasAllDependencies ?
        text,
        //  : "Install Dependencies (Needs Adminstrator rights)",
        style: TextStyle(color: HexColor("#282828")),
      ),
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
