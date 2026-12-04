# Reuse Flutter's HarfBuzz font subsetter for OpenType PDF fallback fonts.
get_directory_property(AGP_FLUTTER_ROOT DIRECTORY flutter DEFINITION FLUTTER_ROOT)
get_directory_property(AGP_FONT_SUBSET_PLATFORM DIRECTORY flutter
  DEFINITION FLUTTER_TARGET_PLATFORM)
set(AGP_ENGINE_CACHE "${AGP_FLUTTER_ROOT}/bin/cache/artifacts/engine/${AGP_FONT_SUBSET_PLATFORM}")
# A cross-target SDK cache may only have the host's font subsetter.
install(PROGRAMS "${AGP_ENGINE_CACHE}/font-subset${CMAKE_EXECUTABLE_SUFFIX}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime OPTIONAL)
install(FILES "${AGP_FLUTTER_ROOT}/bin/cache/pkg/sky_engine/LICENSE"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" RENAME LICENSE.font-subset
  COMPONENT Runtime)
