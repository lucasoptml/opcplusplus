cmake_minimum_required(VERSION 3.16)
project(opcplusplus LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(OPCPP_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/opcplusplus")

set(OPCPP_SOURCES
    "${OPCPP_ROOT}/Inc/md5/md5.c"
    "${OPCPP_ROOT}/Src/RegexSource.cpp"
)

if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    list(APPEND OPCPP_SOURCES "${OPCPP_ROOT}/Src/LinuxUnity.cpp")
else()
    list(APPEND OPCPP_SOURCES "${OPCPP_ROOT}/Src/opCPPSource.cpp")
endif()

if(WIN32)
    list(APPEND OPCPP_SOURCES "${OPCPP_ROOT}/Src/WindowsSource.cpp")
elseif(NOT CMAKE_SYSTEM_NAME STREQUAL "Linux")
    list(APPEND OPCPP_SOURCES "${OPCPP_ROOT}/Src/LinuxSource.cpp")
endif()

add_executable(opcplusplus ${OPCPP_SOURCES})

if(CMAKE_CXX_COMPILER_ID STREQUAL "GNU")
    target_compile_options(opcplusplus PRIVATE $<$<COMPILE_LANGUAGE:CXX>:-fpermissive>)
endif()

target_include_directories(opcplusplus PRIVATE
    "${OPCPP_ROOT}/Inc"
    "${OPCPP_ROOT}/Inc/opstl"
    "${OPCPP_ROOT}/Inc/md5"
    "${OPCPP_ROOT}/Inc/fastdelegate"
    "${OPCPP_ROOT}/Src"
)

target_compile_definitions(opcplusplus PRIVATE
    OPCPP
    $<$<BOOL:${WIN32}>:WIN32;_CONSOLE>
)

if(MSVC)
    string(REPLACE "/GR" "" CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS}")
    target_compile_options(opcplusplus PRIVATE
        /W3
        /GR-
        /bigobj
        /wd4996
        /wd4351
        /wd4103
    )
else()
    target_compile_options(opcplusplus PRIVATE
        -fno-rtti
        -Wno-deprecated-declarations
    )
endif()
