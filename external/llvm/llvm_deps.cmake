#=========================== begin_copyright_notice ============================
#
# Copyright (C) 2021 Intel Corporation
#
# SPDX-License-Identifier: MIT
#
#============================ end_copyright_notice =============================

# Top level cmake script for handling LLVM and LLVM-based projects.
# This script will add all LLVM hooks and LLVM script itself. Each of
# these files will handle Source and Prebuilds mode.
#
# There are two kinds of hooks: before LLVM -- source hook -- and
# after LLVM -- prebuilds hook. Source hook handles mode for one LLVM
# project and, if Source mode is picked, registers external LLVM project.
# Prebuild hook handles case when LLVM itself picked Prebuilds mode so
# external projects were not added to build. In this case if project
# wants to build from source it should handle build with prebuilt LLVM.

cmake_policy(VERSION 3.13.4)

include_guard(DIRECTORY)

set(CMAKE_MODULE_PATH ${CMAKE_CURRENT_LIST_DIR} ${CMAKE_MODULE_PATH})
option(IGC_OPTION__LLVM_LLD "Link LLD into IGC" ON)

# Get preferred version of LLVM.
include(llvm_preferred_version)
set(IGC_OPTION__LLVM_PREFERRED_VERSION ${DEFAULT_IGC_LLVM_VERSION} CACHE STRING "Preferred version of LLVM to use")

string(REGEX MATCH "^[0-9]+" IGC_OPTION__LLVM_PREFERRED_VERSION_MAJOR "${IGC_OPTION__LLVM_PREFERRED_VERSION}")
if(WIN32)
  set(IGC_OPTION__LLVM_WORKSPACE_VERSION ${IGC_OPTION__LLVM_PREFERRED_VERSION})
else()
  set(IGC_OPTION__LLVM_WORKSPACE_VERSION ${IGC_OPTION__LLVM_PREFERRED_VERSION_MAJOR})
endif()

set(IGC_LLVM_WORKSPACE ${CMAKE_CURRENT_BINARY_DIR}/llvm-deps-${IGC_OPTION__LLVM_PREFERRED_VERSION})
set(IGC_LLVM_WORKSPACE_SRC ${IGC_LLVM_WORKSPACE}/src)

# Get useful macros for llvm hooks.
include(llvm_utils)

if(IGC_OPTION__LLVM_MODE STREQUAL "Prebuilds" AND WIN32)
  set(IGC_OPTION__CLANG_MODE "Prebuilds")
  set(IGC_OPTION__LLD_MODE "Prebuilds")
endif()

# Include Source hooks.
# Clang source hook. Currently it unconditionally sets Source mode.
include(llvm_clang_source_hook)

# SPIRV translator source hook.
include(llvm_spirv_source_hook)

# LLD source hook. Skip for interim, it will be handled separately.
if(IGC_OPTION__LLVM_LLD AND NOT IGC_BUILD_LLVM_INTERIM)
  include(llvm_lld_source_hook)
endif()

# Process LLVM.
include(llvm)

# Include prebuild hooks after processing LLVM.
# SPIRV translator prebuilds hook.
include(llvm_spirv_prebuilds_hook)

# Clean up cmake module path from these scripts.
list(REMOVE_AT CMAKE_MODULE_PATH 0)
