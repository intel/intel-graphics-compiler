/*========================== begin_copyright_notice ============================

Copyright (C) 2023-2026 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/
#pragma once

#include "${description_header}"
#include "GenISAIntrinsics/GenIntrinsicDefinitionSupport.h"
#include "GenISAIntrinsics/LlvmTypesMapping.h"
% if family:
#include "GenISAIntrinsics/GenIntrinsicDefinitionTraits.h"
#include <tuple>
% for header in enum_headers:
#include "${header}"
% endfor
% endif
#include "llvmWrapper/Support/ModRef.h"
#include "llvm/IR/Attributes.h"
#include <array>
#include <utility>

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
class IntrinsicDefinition<llvm::GenISAIntrinsic::ID::${el.name}>
% if family:
    : public IntrinsicDescription<llvm::GenISAIntrinsic::ID::${el.name}>
% endif
{
public:
    static constexpr llvm::GenISAIntrinsic::ID scID = llvm::GenISAIntrinsic::ID::${el.name};
    using DescriptionT = IntrinsicDescription<scID>;
    using Argument = DescriptionT::Argument;

    static const char* scFunctionRootName;

    static constexpr bool scIsVariadic = ${str(getattr(el, 'is_variadic', False)).lower()};

    static constexpr TypeDescription scResTypes{
        ${IntrinsicFormatter.get_type_definition(el.return_definition.type_definition)}::scType
    };
    % if hasattr(el, 'arguments') and el.arguments and len(el.arguments) > 0:

    ## All comments are stored in another member due to preserve `constexpr`
    static constexpr std::array<ArgumentDescription, static_cast<uint32_t>(Argument::Count)> scArguments{
        % for arg in el.arguments:
        ${IntrinsicFormatter.get_argument_entry(arg, loop.last)}
        % endfor
    };
    % endif
% if family:
    % for arg in el.arguments:

    struct ${arg.name} {
        static constexpr Argument Index = Argument::${arg.name};
#if defined(_DEBUG) || defined(_RELEASE_INTERNAL)
        static constexpr const char *Name = "${arg.name}";
#endif
        static constexpr auto Type = scArguments[static_cast<unsigned>(Index)].m_Type;
        % if arg.enum_type:
        using EnumType = ${arg.enum_type.name};
        % endif
        % if arg.constant:
        static constexpr bool IsConstant = true;
        % endif
        % if arg.bitmask:
        static constexpr bool IsBitMask = true;
        % endif
    };
    % endfor
    using Arguments = std::tuple<${', '.join(arg.name for arg in el.arguments)}>;
    template <Argument A> using ArgumentInfo = std::tuple_element_t<static_cast<unsigned>(A), Arguments>;

    struct TypeBindings {
        using ResultType = llvm::intrinsic::TypeBinding<llvm::intrinsic::TypeArgument::Result>;
    % for arg in el.arguments:
        using ${arg.name}Type = llvm::intrinsic::TypeBinding<Argument::${arg.name}>;
    % endfor
    };

    struct ValueBindings {
    % for arg in el.arguments:
        using ${arg.name}Value = llvm::intrinsic::ArgumentBinding<
            Argument::${arg.name}, llvm::IntrinsicArgumentTraits<${arg.name}>::ValueType *>;
    % endfor
    };
% endif

    static const char* scMainComment;
    static const char* scResultComment;
    % if hasattr(el, 'arguments') and el.arguments and len(el.arguments) > 0:

    static const std::array<const char*, static_cast<uint32_t>(Argument::Count)> scArgumentComments;
    % endif
    % if hasattr(el, 'attributes') and el.attributes and len(el.attributes) > 0:

    static constexpr std::array scAttributeKinds = {
        % for attr in el.attributes:
        ${IntrinsicFormatter.get_attribute_entry(attr, loop.last)}
        % endfor
    };
    % endif
    % if hasattr(el, 'param_attributes') and el.param_attributes and len(el.param_attributes) > 0:

    static constexpr std::array scParamAttributeKinds = {
        % for attr in el.param_attributes:
        ${IntrinsicFormatter.get_param_attributes_entry(attr, loop.last)}
        % endfor
    };
    % endif
    % if hasattr(el, 'memory_effects'):

    static constexpr auto scMemoryEffects =
        ${IntrinsicFormatter.get_memory_effects_from_restrictions(el.memory_effects)};
    % endif
};

% endfor
} // namespace IGC
