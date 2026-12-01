get_directory_property(AGP_FLUTTER_ROOT DIRECTORY flutter
  DEFINITION FLUTTER_ROOT)
file(TO_CMAKE_PATH "${AGP_FLUTTER_ROOT}" AGP_FLUTTER_ROOT)
if(WIN32)
  set(AGP_DART_SUFFIX ".exe")
  set(AGP_BUNDLE_DIR "${BUILD_BUNDLE_DIR}")
else()
  set(AGP_BUNDLE_DIR "\$ENV{DESTDIR}\${CMAKE_INSTALL_PREFIX}")
endif()
set(AGP_APP_DIR "${CMAKE_CURRENT_SOURCE_DIR}/..")
install(CODE "
  execute_process(
    COMMAND \"${AGP_FLUTTER_ROOT}/bin/cache/dart-sdk/bin/dart${AGP_DART_SUFFIX}\"
      --packages=.dart_tool/package_config.json tool/package_e5.dart
      \"${AGP_BUNDLE_DIR}/data/embedding-models\"
      \"${CMAKE_BINARY_DIR}/e5-cache\"
    WORKING_DIRECTORY \"${AGP_APP_DIR}\"
    RESULT_VARIABLE AGP_E5_RESULT)
  if(NOT AGP_E5_RESULT STREQUAL \"0\")
    message(FATAL_ERROR \"Failed to package the pinned E5 bundle\")
  endif()
" COMPONENT Runtime)
install(DIRECTORY "${AGP_APP_DIR}/linux/licenses/e5"
  DESTINATION "${CMAKE_INSTALL_PREFIX}/licenses" COMPONENT Runtime)
