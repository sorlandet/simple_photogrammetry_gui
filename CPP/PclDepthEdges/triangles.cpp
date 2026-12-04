#include "depth_grid_io.h"

#include <pcl/point_types.h>
#include <pcl/surface/organized_fast_mesh.h>

#include <cstdint>

int main(int argc, char* argv[]) {
    int width = 0;
    int height = 0;
    if (argc != 3 || !parse_dimension(argv[1], width) || !parse_dimension(argv[2], height)
            || width > (std::numeric_limits<int>::max() / 2) / height) {
        std::cerr << "Usage: pcl_depth_triangles WIDTH HEIGHT\n";
        return 2;
    }

    // Read row-major camera-space XYZ with NaN for missing depth, then write triangle indices.
    auto cloud = pcl::make_shared<pcl::PointCloud<pcl::PointXYZ>>(width, height);
    cloud->is_dense = false;
    std::vector<float> coordinates(cloud->size() * 3);
    if (!read_float_grid(coordinates)) {
        std::cerr << "Expected WIDTH * HEIGHT triples of float32 coordinates\n";
        return 2;
    }
    for (std::size_t i = 0; i < cloud->size(); ++i) {
        const float* point = coordinates.data() + 3 * i;
        (*cloud)[i] = pcl::PointXYZ(point[0], point[1], point[2]);
    }

    using Mesher = pcl::OrganizedFastMesh<pcl::PointXYZ>;
    Mesher mesher;
    mesher.setInputCloud(cloud);
    mesher.setTriangulationType(Mesher::TRIANGLE_ADAPTIVE_CUT);
    mesher.setTrianglePixelSize(1);
    mesher.storeShadowedFaces(false);
    mesher.useDepthAsDistance(true);
    mesher.setMaxEdgeLength(0.f, 0.02f);

    std::vector<pcl::Vertices> polygons;
    mesher.reconstruct(polygons);
    std::vector<std::int32_t> indices;
    indices.reserve(polygons.size() * 3);
    for (const auto& polygon : polygons) {
        indices.insert(indices.end(), polygon.vertices.begin(), polygon.vertices.end());
    }
    std::cout.write(reinterpret_cast<const char*>(indices.data()),
                    static_cast<std::streamsize>(indices.size() * sizeof(std::int32_t)));
    return std::cout.flush() ? 0 : 1;
}
