# A native MCP stdio bridge keeps archive access in the desktop process.
get_directory_property(DUO_FLUTTER DIRECTORY flutter DEFINITION FLUTTER_ROOT)
file(TO_CMAKE_PATH "${DUO_FLUTTER}" DUO_FLUTTER)
if(WIN32)
  set(DUO_EXE_SUFFIX ".exe")
endif()
set(DUO_BRIDGE "duo-agent-bridge${DUO_EXE_SUFFIX}")
set(DUO_BRIDGE_SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/../tool/agent_bridge.dart")
add_custom_command(
  OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/${DUO_BRIDGE}"
  COMMAND "${DUO_FLUTTER}/bin/cache/dart-sdk/bin/dart${DUO_EXE_SUFFIX}"
          compile exe "${DUO_BRIDGE_SOURCE}" -o "${CMAKE_CURRENT_BINARY_DIR}/${DUO_BRIDGE}"
  WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/.."
  DEPENDS "${DUO_BRIDGE_SOURCE}" "${CMAKE_CURRENT_SOURCE_DIR}/../pubspec.lock"
  VERBATIM)
add_custom_target(duo_agent_bridge ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/${DUO_BRIDGE}")
add_dependencies(${BINARY_NAME} duo_agent_bridge)
install(PROGRAMS "${CMAKE_CURRENT_BINARY_DIR}/${DUO_BRIDGE}"
        DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)

