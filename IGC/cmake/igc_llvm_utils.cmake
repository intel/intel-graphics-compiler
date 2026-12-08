#=========================== begin_copyright_notice ============================
#
# Copyright (C) 2020-2021 Intel Corporation
#
# SPDX-License-Identifier: MIT
#
#============================ end_copyright_notice =============================

include_guard(DIRECTORY)

# Absolute path to the shared Python helper imported by IGC lit suites
get_filename_component(IGC_LIT_COMMON_DIR "${CMAKE_CURRENT_LIST_DIR}/../lit_common" ABSOLUTE)

# Convenience function to get list of LLVM components for
# target_link_library. If LLVM was configured with llvm dylib, then
# included in dylib llvm targets should be replaced with LLVM
# lib. Otherwise, just return passed libraries.
# ret -- name of variable with returned targets list. All other
# arguments are targets to process.
function(igc_get_llvm_targets RET)
  set(TARGETS ${ARGN})

  if (LLVM_LINK_LLVM_DYLIB)
    # Drop all components, though it is probably not right
    # and llvm_map_components_to_libnames should be used as filter.
    # However, in external build it returns empty list for "all"
    # so filtering is not really done.
    if ("${LLVM_DYLIB_COMPONENTS}" STREQUAL "all")
      set(TARGETS "")
    else()
      list(REMOVE_ITEM TARGETS ${LLVM_DYLIB_COMPONENTS})
    endif()
  endif()

  # Expand rest of components names to target names.
  llvm_map_components_to_libnames(TARGETS ${TARGETS})

  if (LLVM_LINK_LLVM_DYLIB)
    set(TARGETS ${TARGETS} LLVM)
  endif()

  if(IGC_OPTION__LLVM_MODE STREQUAL PREBUILDS_MODE_NAME AND WIN32)
    set(PRE_BUILT_TARGETS)
    foreach(tmp_name ${TARGETS})
        unset(found_name CACHE)

        find_library(found_name_release ${tmp_name} PATHS "${LLVM_DIR}/Release/lib")

        if("${found_name_release}" STREQUAL "${found_name_release}-NOTFOUND")
          message(FATAL_ERROR
          "Cannot find ${tmp_name} in Release version in ${LLVM_DIR}")
        endif()

        find_library(found_name_debug ${tmp_name} PATHS "${LLVM_DIR}/Debug/lib")

        if("${found_name_debug}" STREQUAL "${found_name_debug}-NOTFOUND")
          message(FATAL_ERROR
          "Cannot find ${tmp_name} in Debug version in ${LLVM_DIR}")
        endif()

        # Add lib as imported target if not already added
        if (NOT TARGET ${tmp_name})
          add_library(${tmp_name} UNKNOWN IMPORTED)
          set_target_properties(${tmp_name} PROPERTIES
            IMPORTED_LOCATION_RELEASE "${found_name_release}"
            IMPORTED_LOCATION_RELEASEINTERNAL "${found_name_release}"
            IMPORTED_LOCATION_DEBUG "${found_name_debug}"
            # Disable .pdb file not found warnings for imported llvm libs
            LINK_FLAGS "/ignore:4099"
            )
        endif()
        list(APPEND PRE_BUILT_TARGETS ${tmp_name})
    endforeach()

    set(TARGETS ${PRE_BUILT_TARGETS})
  endif()

  set(${RET} ${TARGETS} PARENT_SCOPE)
endfunction()

# Simple wrapper around configure_lit_site_cfg that allows
# generator expressions in configured lit config.
function(igc_configure_lit_site_cfg in out)
  set(temp_cfg ${CMAKE_CURRENT_BINARY_DIR}/temp.cfg.py)

  # Generate temporary site config with LLVM variables filled.
  configure_lit_site_cfg(
    ${in}
    ${temp_cfg}
    ${ARGN}
    )

  # Need to regenerate again to use generator expressions that are not
  # expanded in configure_file.
  file(GENERATE
    OUTPUT ${out}
    INPUT ${temp_cfg}
    )
endfunction()

function(igc_add_lit_target target binary_dir comment)
  cmake_parse_arguments(ARG "" "" "EXTRA;DEPENDS;SOURCES" ${ARGN})
  if(DEFINED ENV{COMPONENT_BRANCH} OR DEFINED ENV{BUILD_VERSION} OR DEFINED ENV{CI})
    # Drop the default --succinct so passing tests are shown in CI.
    set(LIT_ARGS --verbose)
  else()
    set(LIT_ARGS "${LLVM_LIT_ARGS}")
    separate_arguments(LIT_ARGS)
  endif()
  if (NOT CMAKE_CFG_INTDIR STREQUAL ".")
    list(APPEND LIT_ARGS --param build_mode=${CMAKE_CFG_INTDIR})
  endif ()

  list(APPEND LIT_ARGS ${ARG_EXTRA})
  # Get the path to the lit to *run* tests with.  This can be overriden by
  # the user by specifying -DLLVM_EXTERNAL_LIT=<path-to-lit.py>
  get_llvm_lit_path(
    lit_base_dir
    lit_file_name
    ALLOW_EXTERNAL
    )

  set(LIT_COMMAND "${PYTHON_EXECUTABLE};${lit_base_dir}/${lit_file_name}")
  list(APPEND LIT_COMMAND ${LIT_ARGS})
  set(run_tests_stamp_file "${binary_dir}/run_${target}.stamp")
  add_custom_command(
    OUTPUT "${run_tests_stamp_file}"
    COMMAND ${LIT_COMMAND} "${binary_dir}"
    COMMAND ${CMAKE_COMMAND} -E touch "${run_tests_stamp_file}"
    DEPENDS ${ARG_DEPENDS}
    COMMENT "${comment}"
    USES_TERMINAL
    )
  add_custom_target(${target}
    DEPENDS "${run_tests_stamp_file}"
    SOURCES ${ARG_SOURCES}
    )
  # Tests should be excluded from "Build Solution".
  set_target_properties(${target} PROPERTIES EXCLUDE_FROM_DEFAULT_BUILD ON)

  # dry-<target> builds what <target> needs without running lit. The manifest
  # (suite directory, then lit command) lets scripts run lit like <target>.
  add_custom_target(dry-${target} DEPENDS ${ARG_DEPENDS})
  add_dependencies(${target} dry-${target})
  set_target_properties(dry-${target} PROPERTIES
    EXCLUDE_FROM_DEFAULT_BUILD ON
    FOLDER "Tests/LIT Tests"
    )
  set(manifest "${binary_dir}" ${LIT_COMMAND})
  if (NOT CMAKE_CFG_INTDIR STREQUAL ".")
    string(REPLACE "${CMAKE_CFG_INTDIR}" "$<CONFIG>" manifest "${manifest}")
  endif ()
  string(REPLACE ";" "\n" manifest "${manifest}")
  file(GENERATE
    OUTPUT "${CMAKE_BINARY_DIR}/igc-lit-suites/$<CONFIG>/${target}"
    CONTENT "${manifest}\n"
    )
endfunction()

# With IGC_OPTION__LIT_TESTS_BUILD_ONLY, the default build only builds what
# <target> needs, and marks <target> for running separately.
function(igc_lit_target_in_default_build target)
  if(IGC_OPTION__LIT_TESTS_BUILD_ONLY AND TARGET dry-${target})
    set_target_properties(dry-${target} PROPERTIES EXCLUDE_FROM_ALL OFF)
    file(GENERATE
      OUTPUT "${CMAKE_BINARY_DIR}/igc-default-lit-suites/$<CONFIG>/${target}"
      CONTENT ""
      )
  else()
    set_target_properties(${target} PROPERTIES EXCLUDE_FROM_ALL OFF)
  endif()
endfunction()

# Helper macro to set LLVM_EXTERNAL_LIT variable for LLVM lit tests.
# Variable can be overridden from command line to set custom lit tool.
macro(igc_find_external_lit)
  list(APPEND paths_to_lit ${LLVM_SOURCE_DIR}/utils/lit)
  find_file(LLVM_EXTERNAL_LIT
    NAMES llvm-lit llvm-lit.py lit.py lit
    HINTS ${paths_to_lit}
    DOC "Path to lit utility"
    )

  if(NOT LLVM_EXTERNAL_LIT)
    message(FATAL_ERROR "llvm-lit is not found, please specify it with LLVM_EXTERNAL_LIT variable")
  endif()
endmacro()

# Helper function to add tablegenning and set
# include flags for current directories.
function(igc_tablegen)
  list(APPEND LLVM_TABLEGEN_FLAGS "-I=${CMAKE_CURRENT_SOURCE_DIR}" "-I=${CMAKE_CURRENT_BINARY_DIR}")
  # LLVM 24 renamed tablegen() to tablegen_internal().
  if(COMMAND tablegen_internal)
    tablegen_internal(${ARGN})
  else()
    tablegen(${ARGN})
  endif()
  set(TABLEGEN_OUTPUT ${TABLEGEN_OUTPUT} PARENT_SCOPE)
endfunction()
