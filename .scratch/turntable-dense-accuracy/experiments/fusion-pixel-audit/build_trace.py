"""Build a trace-only OpenMVS library from an existing macOS Ninja build."""

import argparse
from pathlib import Path
import shlex
import subprocess


OBJECT = 'libs/MVS/CMakeFiles/MVS.dir/SceneDensify.cpp.o'
LIBRARY = 'bin/libMVS.dylib'


def instrument(source):
    lookup = '\tCLISTDEFIDX(MapPixel,IIndex) clusterMembers;'
    capture = '\t\t\tif (bRecycleDropped)\n\t\t\t\tclusterMembers.push_back(MapPixel{ID, x});'
    reset = '\t\t\t\t\tclusterMembers.clear();\n\t\t\t\t}'
    result = '\t\t\t\t\t\tpointcloud.pointViews.emplace_back(fusedViews);'
    edits = {
        '#include "ConfidenceCUDA.h"': '#include "ConfidenceCUDA.h"\n#include <cstdlib>\n#include <fstream>',
        lookup: lookup + '''
\tstd::ofstream pixelTrace;
\tif (const char* filename = std::getenv("OPENMVS_FUSION_PIXEL_TRACE")) {
\t\tpixelTrace.exceptions(std::ios::failbit | std::ios::badbit);
\t\tpixelTrace.open(filename);
\t\tpixelTrace << "# point_index then tuples of (image_index image_id x y) in cluster order\\n";
\t}''',
        capture: capture.replace('if (bRecycleDropped)', 'if (bRecycleDropped || pixelTrace.is_open())'),
        result: result + '''
\t\t\t\t\t\tif (pixelTrace.is_open()) {
\t\t\t\t\t\t\tpixelTrace << pointcloud.points.size() - 1;
\t\t\t\t\t\t\tfor (const MapPixel& member: clusterMembers) {
\t\t\t\t\t\t\t\tpixelTrace << ' ' << member.ID << ' ' << scene.images[member.ID].ID
\t\t\t\t\t\t\t\t           << ' ' << member.x.x << ' ' << member.x.y;
\t\t\t\t\t\t\t}
\t\t\t\t\t\t\tpixelTrace << '\\n';
\t\t\t\t\t\t}''',
        reset: '''\t\t\t\t}
\t\t\t\tif (bRecycleDropped || pixelTrace.is_open())
\t\t\t\t\tclusterMembers.clear();''',
    }
    for before, after in edits.items():
        if source.count(before) != 1:
            raise ValueError('The trace requires the expected SceneDensify.cpp anchors from OpenMVS 8dad1e7')
        source = source.replace(before, after)
    return source


def build_trace(build, output):
    raw = subprocess.check_output(['ninja', '-t', 'commands', 'bin/DensifyPointCloud'], cwd=build, text=True)
    commands = {}
    for line in raw.splitlines():
        args = shlex.split(line)
        if args[:2] == [':', '&&'] and args[-2:] == ['&&', ':']:
            args = args[2:-2]
        if '-o' in args:
            commands[args[args.index('-o') + 1]] = args
    compile_args = commands[OBJECT]
    link_args = commands[LIBRARY]
    original = Path(compile_args[compile_args.index('-c') + 1])
    output.mkdir()
    source = output / original.name
    source.write_text(instrument(original.read_text()))
    object_path = output / 'SceneDensify.cpp.o'
    compile_args[compile_args.index('-c') + 1] = str(source)
    compile_args[compile_args.index('-o') + 1] = str(object_path)
    compile_args[compile_args.index('-MF') + 1] = str(output / 'SceneDensify.cpp.o.d')
    compile_args.extend(['-iquote', str(original.parent)])
    subprocess.run(compile_args, cwd=build, check=True)
    link_args[link_args.index('-o') + 1] = str(output / 'libMVS.dylib')
    link_args[link_args.index(OBJECT)] = str(object_path)
    subprocess.run(link_args, cwd=build, check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('build', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    build_trace(args.build.resolve(), args.output.resolve())
