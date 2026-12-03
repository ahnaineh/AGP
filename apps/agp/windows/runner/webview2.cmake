# Downloads and configures the official Microsoft.Web.WebView2 native SDK for
# static-loader linkage on Windows. If the machine is offline or the download
# fails, leaves AGP_HAS_WEBVIEW2 undefined so the runner still builds cleanly
# with its graceful fallback host (isAvailable() -> false).

function(configure_agp_webview2 TARGET_NAME)
  set(WEBVIEW2_VERSION "1.0.2903.40")
  set(WEBVIEW2_URL
      "https://www.nuget.org/api/v2/package/Microsoft.Web.WebView2/${WEBVIEW2_VERSION}")
  set(WEBVIEW2_DIR "${CMAKE_BINARY_DIR}/webview2")
  set(WEBVIEW2_NUPKG "${WEBVIEW2_DIR}/Microsoft.Web.WebView2.${WEBVIEW2_VERSION}.nupkg")

  set(_wv2_arch "x64")
  if(CMAKE_GENERATOR_PLATFORM MATCHES "^[Aa][Rr][Mm]64$" OR
     CMAKE_SYSTEM_PROCESSOR MATCHES "^[Aa][Rr][Mm]64$")
    set(_wv2_arch "arm64")
  elseif(CMAKE_SIZEOF_VOID_P EQUAL 4)
    set(_wv2_arch "x86")
  endif()

  set(WEBVIEW2_INCLUDE_DIR "${WEBVIEW2_DIR}/build/native/include")
  set(WEBVIEW2_HEADER "${WEBVIEW2_INCLUDE_DIR}/WebView2.h")
  set(WEBVIEW2_LIB "${WEBVIEW2_DIR}/build/native/${_wv2_arch}/WebView2LoaderStatic.lib")

  if(NOT (EXISTS "${WEBVIEW2_HEADER}" AND EXISTS "${WEBVIEW2_LIB}"))
    file(MAKE_DIRECTORY "${WEBVIEW2_DIR}")
    message(STATUS "AGP WebView2: fetching Microsoft.Web.WebView2 ${WEBVIEW2_VERSION}...")
    file(DOWNLOAD
      "${WEBVIEW2_URL}"
      "${WEBVIEW2_NUPKG}"
      STATUS _wv2_dl_status
      TLS_VERIFY ON
      TIMEOUT 60
    )
    list(GET _wv2_dl_status 0 _wv2_dl_code)
    list(GET _wv2_dl_status 1 _wv2_dl_message)

    if(_wv2_dl_code EQUAL 0 AND EXISTS "${WEBVIEW2_NUPKG}")
      file(SIZE "${WEBVIEW2_NUPKG}" _wv2_nupkg_size)
      if(_wv2_nupkg_size GREATER 0)
        if(CMAKE_VERSION VERSION_GREATER_EQUAL "3.18")
          file(ARCHIVE_EXTRACT
            INPUT "${WEBVIEW2_NUPKG}"
            DESTINATION "${WEBVIEW2_DIR}"
          )
        else()
          execute_process(
            COMMAND "${CMAKE_COMMAND}" -E tar xf "${WEBVIEW2_NUPKG}"
            WORKING_DIRECTORY "${WEBVIEW2_DIR}"
            RESULT_VARIABLE _wv2_extract_rc
          )
          if(NOT _wv2_extract_rc EQUAL 0)
            message(STATUS "AGP WebView2: archive extraction failed (code ${_wv2_extract_rc}); using fallback host")
          endif()
        endif()
      else()
        file(REMOVE "${WEBVIEW2_NUPKG}")
        message(STATUS "AGP WebView2: downloaded package was empty; using fallback host")
      endif()
    else()
      if(EXISTS "${WEBVIEW2_NUPKG}")
        file(REMOVE "${WEBVIEW2_NUPKG}")
      endif()
      message(STATUS "AGP WebView2: download unavailable (${_wv2_dl_message}); building with fallback host")
    endif()
  endif()

  if(EXISTS "${WEBVIEW2_HEADER}" AND EXISTS "${WEBVIEW2_LIB}")
    target_compile_definitions(${TARGET_NAME} PRIVATE AGP_HAS_WEBVIEW2=1)
    target_include_directories(${TARGET_NAME} PRIVATE "${WEBVIEW2_INCLUDE_DIR}")
    target_link_libraries(${TARGET_NAME} PRIVATE
      "${WEBVIEW2_LIB}"
      "shlwapi.lib"
      "version.lib"
    )
    message(STATUS "AGP WebView2: enabled (${WEBVIEW2_VERSION}, ${_wv2_arch})")
  else()
    message(STATUS "AGP WebView2: SDK headers/library not present; building with fallback host")
  endif()
endfunction()
