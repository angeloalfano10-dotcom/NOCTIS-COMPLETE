cmake_minimum_required(VERSION 3.16)
project(noctis_sim C)
set(CMAKE_C_STANDARD 11)

set(SDL2_DIR "${CMAKE_SOURCE_DIR}/deps/SDL2-2.30.12/x86_64-w64-mingw32")
set(LV_CONF_INCLUDE_SIMPLE ON)
set(CONFIG_LV_USE_PRIVATE_API ON)
add_subdirectory(lvgl)
target_include_directories(lvgl PUBLIC "${CMAKE_SOURCE_DIR}/sim" "${SDL2_DIR}/include")
target_compile_definitions(lvgl PUBLIC LV_CONF_INCLUDE_SIMPLE)

file(GLOB_RECURSE NOCTIS_SRC CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/src/*.c")
# The NOCTIS UI (nx/) as the main UI with SleepOS's pages over it, like the assistant firmware.
# -DNOCTIS_NX=OFF builds SleepOS's own face and menu instead, like the SleepOS firmware.
option(NOCTIS_NX "NOCTIS UI (nx) as the main UI" ON)
if(NOCTIS_NX)
    list(REMOVE_ITEM NOCTIS_SRC "${CMAKE_SOURCE_DIR}/src/noctis/os.c")
    file(GLOB NX_SRC CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/nx/*.c")
    set(NX_FONTS "${CMAKE_BINARY_DIR}/nx_fonts.c")
    add_custom_command(OUTPUT ${NX_FONTS}
                       COMMAND python "${CMAKE_SOURCE_DIR}/sim/nx_fonts.py" "${CMAKE_SOURCE_DIR}/nx/fonts" ${NX_FONTS}
                       DEPENDS "${CMAKE_SOURCE_DIR}/sim/nx_fonts.py")
    list(APPEND NOCTIS_SRC ${NX_SRC} ${NX_FONTS})
endif()
add_executable(noctis_sim ${NOCTIS_SRC})
target_include_directories(noctis_sim PRIVATE "${CMAKE_SOURCE_DIR}/src" "${SDL2_DIR}/include" "${SDL2_DIR}/include/SDL2")
if(NOCTIS_NX)
    target_include_directories(noctis_sim PRIVATE "${CMAKE_SOURCE_DIR}/src/noctis" "${CMAKE_SOURCE_DIR}/nx/include")
    target_compile_definitions(noctis_sim PRIVATE NOCTIS_NX=1)
    target_compile_options(noctis_sim PRIVATE -include "${CMAKE_SOURCE_DIR}/sim/nx_compat.h")
endif()
target_link_directories(noctis_sim PRIVATE "${SDL2_DIR}/lib")
target_link_libraries(noctis_sim PRIVATE lvgl mingw32 SDL2main SDL2 m)
add_custom_command(TARGET noctis_sim POST_BUILD COMMAND ${CMAKE_COMMAND} -E copy "${SDL2_DIR}/bin/SDL2.dll" $<TARGET_FILE_DIR:noctis_sim>)
