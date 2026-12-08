/*========================== begin_copyright_notice ============================

Copyright (C) 2023-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/
#pragma once

#include "GenISAIntrinsics/GenIntrinsicDefinitionSupport.h"
% if family:
#include <array>
% endif

namespace IGC
{

<%!
from Intrinsic_generator import IntrinsicFormatter
%>\
<%
IntrinsicFormatter.llvm_major_version=llvm_major_version
%>\
% for el in intrinsic_definitions:
template<>
class IntrinsicDescription<llvm::GenISAIntrinsic::ID::${el.name}>
{
public:
    static constexpr llvm::GenISAIntrinsic::ID scID = llvm::GenISAIntrinsic::ID::${el.name};

    enum class Argument : uint32_t
    {
    % if len(el.arguments) > 0:
        % for arg in el.arguments:
        ${IntrinsicFormatter.get_argument_name(arg, loop.index)}
        % endfor
        Count
    % else:
        Count = 0
    % endif
    };
% if family:
    static constexpr auto Family = llvm::GenISAIntrinsic::Family::${family};
% endif
};

% endfor
% if family:
template <> struct IntrinsicFamilyDescription<llvm::GenISAIntrinsic::Family::${family}> {
    static constexpr std::array<llvm::GenISAIntrinsic::ID, ${len(intrinsic_definitions)}> Items{
    % for el in intrinsic_definitions:
        llvm::GenISAIntrinsic::${el.name}${',' if not loop.last else ''}
    % endfor
    };
};
% endif
} // namespace IGC
% if family:

namespace llvm {
% for el in intrinsic_definitions:
template <> struct IntrinsicDescriptor<GenISAIntrinsic::${el.name}>
    : IGC::IntrinsicDescription<GenISAIntrinsic::${el.name}> {};

% endfor
} // namespace llvm
% endif
