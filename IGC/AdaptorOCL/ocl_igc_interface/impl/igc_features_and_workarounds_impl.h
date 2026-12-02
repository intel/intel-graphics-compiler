/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2021 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include "ocl_igc_interface/igc_features_and_workarounds.h"
#include "ocl_igc_interface/impl/platform_impl.h"
#include "cif/export/muiltiversion.h"

#include "cif/export/pimpl_base.h"
#include "cif/helpers/memory.h"

#include "Compiler/compiler_caps.h"
#include "usc.h"

#include "cif/macros/enable.h"
#include "OCLAPI/oclapi.h"

namespace IGC {

CIF_DECLARE_INTERFACE_PIMPL(IgcFeaturesAndWorkarounds) : CIF::PimplBase {

  OCL_API_CALL CIF_PIMPL_DECLARE_CONSTRUCTOR() { CIF::SafeZeroOut(FeTable); }

  _SUscSkuFeatureTable FeTable;
  OCLCaps OCLCaps;

  // VISA-WA - OPEN : Maybe IGC would prefer to get WA table instead of generating one on its own?

  void SetPlatform(CIF::Multiversion<Platform> * platformPtr) { this->platformPtr = platformPtr; }
  CIF::Multiversion<Platform> *GetPlatform() const { return this->platformPtr; }

protected:
  CIF::Multiversion<Platform> *platformPtr = nullptr;
};

CIF_DEFINE_INTERFACE_TO_PIMPL_FORWARDING_CTOR_DTOR(IgcFeaturesAndWorkarounds);

} // namespace IGC

#include "cif/macros/disable.h"
