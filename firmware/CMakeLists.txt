cmake_minimum_required(VERSION 3.16)
# Space Micro — firmware para AI Micro Board3 (derivado do AI Micro Basic 0.1.0, MIT).
set(PROJECT_VER "0.2.0-space-micro")
include($ENV{IDF_PATH}/tools/cmake/project.cmake)
idf_build_set_property(MINIMAL_BUILD ON)
project(space_micro)
if(NOT "${IDF_VERSION_MAJOR}.${IDF_VERSION_MINOR}.${IDF_VERSION_PATCH}" STREQUAL "5.5.4")
    message(FATAL_ERROR "This project requires ESP-IDF 5.5.4")
endif()
