# SleepOS firmware for the Waveshare ESP32-S3-Touch-LCD-4B (ESP-IDF 5.4).
# Build: build.bat (or idf.py build from an ESP-IDF terminal). The OS code lives in ../src/noctis
# and is shared with the PC simulator.
cmake_minimum_required(VERSION 3.16)
include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(sleepos)
