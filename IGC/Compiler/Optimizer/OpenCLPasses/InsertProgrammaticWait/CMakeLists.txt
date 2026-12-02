#=========================== begin_copyright_notice ============================
#
# Copyright (C) 2026 Intel Corporation
#
# SPDX-License-Identifier: MIT
#
#============================ end_copyright_notice =============================

include_directories("${CMAKE_CURRENT_SOURCE_DIR}")


set(IGC_BUILD__SRC__InsertProgrammaticWait
    "${CMAKE_CURRENT_SOURCE_DIR}/InsertProgrammaticWait.cpp"
  )
set(IGC_BUILD__SRC__OpenCLPasses_InsertProgrammaticWait ${IGC_BUILD__SRC__InsertProgrammaticWait} PARENT_SCOPE)

set(IGC_BUILD__HDR__InsertProgrammaticWait
    "${CMAKE_CURRENT_SOURCE_DIR}/InsertProgrammaticWait.hpp"
  )
set(IGC_BUILD__HDR__OpenCLPasses_InsertProgrammaticWait ${IGC_BUILD__HDR__InsertProgrammaticWait} PARENT_SCOPE)


igc_sg_register(
    Compiler__OpenCLPasses_InsertProgrammaticWait
    "InsertProgrammaticWait"
    FILES
      ${IGC_BUILD__SRC__InsertProgrammaticWait}
      ${IGC_BUILD__HDR__InsertProgrammaticWait}
  )
