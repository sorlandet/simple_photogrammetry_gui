#include "depth_grid_io.h"

#include <pcl/features/organized_edge_detection.h>
#include <pcl/point_types.h>

#include <cmath>

int main(int argc, char* argv[]) {
    int width = 0;
    int height = 0;
    if (argc != 3 || !parse_dimension(argv[1], width) || !parse_dimension(argv[2], height)
            || width > std::numeric_limits<int>::max() / height) {
        std::cerr << "Usage: pcl_depth_edges WIDTH HEIGHT\n";
        return 2;
    }

    // Read camera-space Z as row-major float32 and write one mask byte per pixel.
    auto cloud = pcl::make_shared<pcl::PointCloud<pcl::PointXYZ>>(width, height);
    cloud->is_dense = false;
    std::vector<float> depth(cloud->size());
    if (!read_float_grid(depth)) {
        std::cerr << "Expected WIDTH * HEIGHT float32 depth values\n";
        return 2;
    }
    for (std::size_t index = 0; index < depth.size(); ++index) {
        const float z = depth[index];
        (*cloud)[index] = pcl::PointXYZ(
            0, 0, std::isfinite(z) && z > 0 ? z : std::numeric_limits<float>::quiet_NaN());
    }

    using Detector = pcl::OrganizedEdgeBase<pcl::PointXYZ, pcl::Label>;
    Detector detector;
    detector.setInputCloud(cloud);
    detector.setDepthDisconThreshold(0.02f);
    detector.setEdgeType(Detector::EDGELABEL_OCCLUDED);
    pcl::PointCloud<pcl::Label> labels;
    std::vector<pcl::PointIndices> indices;
    detector.compute(labels, indices);

    std::vector<char> occluded(labels.size());
    for (std::size_t index = 0; index < labels.size(); ++index) {
        occluded[index] = (labels[index].label & Detector::EDGELABEL_OCCLUDED) != 0;
    }
    std::cout.write(occluded.data(), static_cast<std::streamsize>(occluded.size()));
    return std::cout.flush() ? 0 : 1;
}
