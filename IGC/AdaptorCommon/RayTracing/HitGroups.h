/*========================== begin_copyright_notice ============================

Copyright (C) 2021 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#pragma once

#include <string>
#include <optional>

#include "ConstantsEnums.h"

#include "common/LLVMWarningsPush.hpp"
#include "common/LLVMWarningsPop.hpp"

namespace IGC {

struct HitGroupInfo
{
    std::string HitGroupName;
    RTStackFormat::HIT_GROUP_TYPE Type;
    std::string ClosestHit;
    std::string Intersection;
    std::string AnyHit;
};

// Declared outside the struct and defined in MDFrameWork.cpp: MDFramework
// autogen.py parses every line inside a struct as a field and cannot parse
// function bodies at namespace scope, and this header is also built as C++17.
bool operator==(const HitGroupInfo &LHS, const HitGroupInfo &RHS);

} // namespace IGC
