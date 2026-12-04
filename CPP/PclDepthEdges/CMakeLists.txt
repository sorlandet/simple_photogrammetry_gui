cmake_minimum_required(VERSION 3.16)
project(PclDepthEdges LANGUAGES C CXX)

find_package(PCL 1.12 REQUIRED COMPONENTS features surface)

add_executable(pcl_depth_edges main.cpp)
target_compile_features(pcl_depth_edges PRIVATE cxx_std_17)
target_link_libraries(pcl_depth_edges PRIVATE pcl_features)

add_executable(pcl_depth_triangles triangles.cpp)
target_compile_features(pcl_depth_triangles PRIVATE cxx_std_17)
target_link_libraries(pcl_depth_triangles PRIVATE pcl_surface)
