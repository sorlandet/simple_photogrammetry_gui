#include "depth_grid_io.h"

#include <pcl/features/integral_image_normal.h>
#include <pcl/point_types.h>

#include <cmath>

int main(int argc, char* argv[]) {
    int width = 0, height = 0;
    if (argc != 3 || !parse_dimension(argv[1], width) || !parse_dimension(argv[2], height)
            || width <= 10 || height <= 10 || width > (std::numeric_limits<int>::max() / 3) / height) {
        std::cerr << "Usage: pcl_depth_normals WIDTH HEIGHT (both at least 11)\n";
        return 2;
    }
    auto cloud = pcl::make_shared<pcl::PointCloud<pcl::PointXYZ>>(width, height);
    cloud->is_dense = false;
    std::vector<float> xyz(cloud->size() * 3);
    if (!read_float_grid(xyz)) {
        std::cerr << "Expected WIDTH * HEIGHT triples of float32 camera-space XYZ\n";
        return 2;
    }
    const auto missing = std::numeric_limits<float>::quiet_NaN();
    for (std::size_t i = 0; i < cloud->size(); ++i) {
        const float* p = xyz.data() + 3 * i;
        const bool valid = std::isfinite(p[0]) && std::isfinite(p[1]) && std::isfinite(p[2]) && p[2] > 0;
        (*cloud)[i] = valid ? pcl::PointXYZ(p[0], p[1], p[2]) : pcl::PointXYZ(missing, missing, missing);
    }
    using Estimator = pcl::IntegralImageNormalEstimation<pcl::PointXYZ, pcl::Normal>;
    Estimator estimator;
    estimator.setNormalEstimationMethod(Estimator::AVERAGE_3D_GRADIENT);
    estimator.setBorderPolicy(Estimator::BORDER_POLICY_IGNORE);
    // PCL's depth-jump threshold is 2 * factor * (abs(z) + 1), about .02 near Z = 3.
    estimator.setMaxDepthChangeFactor(.0025f);
    estimator.setNormalSmoothingSize(5.f);
    estimator.setDepthDependentSmoothing(false);
    estimator.setViewPoint(0.f, 0.f, 0.f);
    estimator.setInputCloud(cloud);
    pcl::PointCloud<pcl::Normal> normals;
    estimator.compute(normals);
    if (normals.size() != cloud->size()) {
        std::cerr << "Expected one normal per original grid pixel\n";
        return 1;
    }
    for (std::size_t i = 0; i < normals.size(); ++i) {
        const auto& n = normals[i];
        const bool valid = std::isfinite((*cloud)[i].z) && std::isfinite(n.normal_x)
            && std::isfinite(n.normal_y) && std::isfinite(n.normal_z);
        xyz[3 * i] = valid ? n.normal_x : missing;
        xyz[3 * i + 1] = valid ? n.normal_y : missing;
        xyz[3 * i + 2] = valid ? n.normal_z : missing;
    }
    std::cout.write(reinterpret_cast<const char*>(xyz.data()),
                    static_cast<std::streamsize>(xyz.size() * sizeof(float)));
    return std::cout.flush() ? 0 : 1;
}
