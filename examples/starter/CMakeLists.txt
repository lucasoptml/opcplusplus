cmake_minimum_required(VERSION 3.16)
project(opcpp_starter LANGUAGES CXX)

find_program(OPCPP_EXECUTABLE NAMES opcplusplus)
if(NOT OPCPP_EXECUTABLE)
  message(FATAL_ERROR "Add opcplusplus to PATH or pass -DOPCPP_EXECUTABLE=/path/to/opcplusplus")
endif()

# Same saved-file command as the extension. Let opC++ handle incremental
# generation, including additions and removals in the input directory.
add_custom_target(generate_actor
  COMMAND "${OPCPP_EXECUTABLE}" -doh Project.doh -ohd Oh -d . -gd Generated -globmode -printxml -sourcemap
  WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
  VERBATIM)
add_executable(actor main.cpp)
add_dependencies(actor generate_actor)
target_compile_features(actor PRIVATE cxx_std_20)
target_include_directories(actor PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
enable_testing()
add_test(NAME reflection COMMAND actor)
set_tests_properties(reflection PROPERTIES PASS_REGULAR_EXPRESSION "Actor has 2 reflected fields")
