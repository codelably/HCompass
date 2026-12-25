cmake_minimum_required(VERSION 3.5.0)
project(hcwindow)
add_library(hcwindow SHARED Window.cpp Input.cpp Document.cpp)
target_compile_features(hcwindow PRIVATE cxx_std_17)
target_link_libraries(hcwindow PRIVATE libace_napi.z.so libnative_avscreen_capture.so libnative_window.so libnative_image.so
    libohinput.so libnative_window_manager.so libnative_display_manager.so libpasteboard.so)
