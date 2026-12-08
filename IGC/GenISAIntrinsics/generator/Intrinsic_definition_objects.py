# ========================== begin_copyright_notice ============================
#
# Copyright (C) 2023-2026 Intel Corporation
#
# SPDX-License-Identifier: MIT
#
# =========================== end_copyright_notice =============================

from typing import List, Set, Optional, Union
from enum import Enum
import yaml

def generate_anchor(self, node):
    if node.tag in (TypeDefinition.yaml_tag, IntrinsicDefinition.yaml_tag):
        return node.anchor_name
    else:
        res = super(yaml.Dumper, self).generate_anchor(node)
        return res

yaml.Dumper.generate_anchor = generate_anchor

def ignore_aliases(self, data):
    if isinstance(data, (TypeDefinition, IntrinsicDefinition, EnumDefinition)):
        return False
    else:
        return True

yaml.Dumper.ignore_aliases = ignore_aliases

def custom_represent_data(self, data):
    res = super(yaml.Dumper, self).represent_data(data)
    if isinstance(data, TypeDefinition):
        res.anchor_name = str(data)
    elif isinstance(data, IntrinsicDefinition):
        res.anchor_name = str(data.name)
    return res

yaml.Dumper.represent_data = custom_represent_data

def increase_indent(self, flow=False, indentless=False):
    """Ensure that lists items are always indented."""
    return super(yaml.Dumper, self).increase_indent(
        flow=flow,
        indentless=False)
yaml.Dumper.increase_indent = increase_indent

class QuotedString(str):  # just subclass the built-in str
    pass

def quoted_scalar(dumper, data):  # a representer to force quotations on scalars
    return dumper.represent_scalar('tag:yaml.org,2002:str', data, style='"')

# add the QuotedString custom type with a forced quotation representer to your dumper
yaml.add_representer(QuotedString, quoted_scalar)

class TypeID(Enum):
    Void = 0
    Integer = 1
    Float = 2
    Vector = 3
    Struct = 4
    Pointer = 5
    Any = 6
    Reference = 7
    TypeList = 8

    def __str__(self):
        return self.name

    @classmethod
    def from_str(cls, value : str):
        for key, val in cls.__members__.items():
            if key == value:
                return val
        else:
            raise ValueError(f"{value} is not present in {cls.__name__}")

def TypeID_representer(dumper, data):
    return dumper.represent_scalar(u'!TypeID', u'%s' % str(data), style='"')

yaml.add_representer(TypeID, TypeID_representer)

def TypeID_constructor(loader, node):
    value = loader.construct_scalar(node)
    return TypeID.from_str(value)

yaml.SafeLoader.add_constructor(u'!TypeID', TypeID_constructor)

class ReferenceExtractionType(Enum):
    NoExtraction = 0
    VectorElement = 1
    PointerElement = 2

    def __str__(self):
        return self.name

    def __repr__(self):
        return '%s("%s")' % (self.__class__.__name__, self)

    @classmethod
    def from_str(cls, value : str):
        for key, val in cls.__members__.items():
            if key == value:
                return val
        else:
            raise ValueError(f"{value} is not present in {cls.__name__}")

def ReferenceExtractionType_representer(dumper, data):
    return dumper.represent_scalar(u'!ReferenceExtractionType', u'%s' % str(data), style='"')

yaml.add_representer(ReferenceExtractionType, ReferenceExtractionType_representer)

def ReferenceExtractionType_constructor(loader, node):
    value = loader.construct_scalar(node)
    return ReferenceExtractionType.from_str(value)

yaml.SafeLoader.add_constructor(u'!ReferenceExtractionType', ReferenceExtractionType_constructor)

class PropertyExtractionKind(Enum):
    """Mirrors IGC::PropertyExtractionKind from LlvmTypesMapping.h.
    Used in ValueBound property-ref dicts to specify which scalar property
    to extract from a referenced argument's type."""
    VectorNumElements = 0
    IntegerBitWidth = 1

    def __str__(self):
        return self.name

    def __repr__(self):
        return '%s("%s")' % (self.__class__.__name__, self)

    @classmethod
    def from_str(cls, value : str):
        for key, val in cls.__members__.items():
            if key == value:
                return val
        else:
            raise ValueError(f"{value} is not present in {cls.__name__}")

def PropertyExtractionKind_representer(dumper, data):
    return dumper.represent_scalar(u'!PropertyExtractionKind', u'%s' % str(data), style='"')

yaml.add_representer(PropertyExtractionKind, PropertyExtractionKind_representer)

def PropertyExtractionKind_constructor(loader, node):
    value = loader.construct_scalar(node)
    return PropertyExtractionKind.from_str(value)

yaml.SafeLoader.add_constructor(u'!PropertyExtractionKind', PropertyExtractionKind_constructor)

class AddressSpace(Enum):
    Undefined = 0
    Private = 1
    Global = 2
    Constant = 3
    Local = 4
    Generic = 5

    def __int__(self):
        return self.value - 1

    def __str__(self):
        return self.name

    def __repr__(self):
        return '%s("%s")' % (self.__class__.__name__, self)

    @classmethod
    def from_str(cls, value : str):
        for key, val in cls.__members__.items():
            if key == value:
                return val
        else:
            raise ValueError(f"{value} is not present in {cls.__name__}")

def AddressSpace_representer(dumper, data):
    return dumper.represent_scalar(u'!AddressSpace', u'%s' % str(data), style='"')

yaml.add_representer(AddressSpace, AddressSpace_representer)

def AddressSpace_constructor(loader, node):
    value = loader.construct_scalar(node)
    return AddressSpace.from_str(value)

yaml.SafeLoader.add_constructor(u'!AddressSpace', AddressSpace_constructor)

class AttributeID(Enum):
    NoUnwind = 0
    NoReturn = 1
    NoDuplicate = 2
    Convergent = 3
    WillReturn = 4

    def __str__(self):
        return self.name

    def __repr__(self):
        return '%s("%s")' % (self.__class__.__name__, self)

    @classmethod
    def from_str(cls, value : str):
        for key, val in cls.__members__.items():
            if key == value:
                return val
        else:
            raise ValueError(f"{value} is not present in {cls.__name__}")

def AttributeID_representer(dumper, data):
    return dumper.represent_scalar(u'!AttributeID', u'%s' % str(data), style='"')

yaml.add_representer(AttributeID, AttributeID_representer)

def AttributeID_constructor(loader, node):
    value = loader.construct_scalar(node)
    return AttributeID.from_str(value)

yaml.SafeLoader.add_constructor(u'!AttributeID', AttributeID_constructor)

class ParamAttributeID(Enum):
    ByRef = 0
    ByVal = 1
    StructRet = 2
    NoCapture = 3

    def __str__(self):
        return self.name

    def __repr__(self):
        return '%s("%s")' % (self.__class__.__name__, self)

    @classmethod
    def from_str(cls, value : str):
        for key, val in cls.__members__.items():
            if key == value:
                return val
        else:
            raise ValueError(f"{value} is not present in {cls.__name__}")

def ParamAttributeID_representer(dumper, data):
    return dumper.represent_scalar(u'!ParamAttributeID', u'%s' % str(data), style='"')

yaml.add_representer(ParamAttributeID, ParamAttributeID_representer)

def ParamAttributeID_constructor(loader, node):
    value = loader.construct_scalar(node)
    return ParamAttributeID.from_str(value)

yaml.SafeLoader.add_constructor(u'!ParamAttributeID', ParamAttributeID_constructor)

class MemoryLocation(Enum):
    ArgMem = 0
    InaccessibleMem = 1
    # Other = 2
    # TODO: Support InaccessibleOrArgMem in a way compatible with LLVM <16 and 16+

    def __str__(self):
        return self.name

    def __repr__(self):
        return '%s("%s")' % (self.__class__.__name__, self)

    @classmethod
    def from_str(cls, value : str):
        for key, val in cls.__members__.items():
            if key == value:
                return val
        else:
            raise ValueError(f"{value} is not present in {cls.__name__}")

def MemoryLocation_representer(dumper, data):
    return dumper.represent_scalar(u'!MemoryLocation', u'%s' % str(data), style='"')

yaml.add_representer(MemoryLocation, MemoryLocation_representer)

def MemoryLocation_constructor(loader, node):
    value = loader.construct_scalar(node)
    return MemoryLocation.from_str(value)

yaml.SafeLoader.add_constructor(u'!MemoryLocation', MemoryLocation_constructor)

# The naming for enum values is aligned with LLVM 16 MemoryEffects/ModRefInfo syntax.
# TODO: Consider adding a static constructor that would translate from "read / write"
# semantics respresented as strings. This could improve readibility for YAML intrinsic
# definitions, as the syntax would map directly onto LLVM 16 IR layout (i.e. onto the
# unified 'memory' attribute syntax).
class MemoryAccessType(Enum):
    NoModRef = 0 # LLVM 16: memory(none)
    Ref = 1      # LLVM 16: memory(read)
    Mod = 2      # LLVM 16: memory(write)
    ModRef = 3   # LLVM 16: memory(readwrite)

    def __str__(self):
        return self.name

    def __repr__(self):
        return '%s("%s")' % (self.__class__.__name__, self)

    @classmethod
    def from_str(cls, value : str):
        for key, val in cls.__members__.items():
            if key == value:
                return val
        else:
            raise ValueError(f"{value} is not present in {cls.__name__}")

def MemoryAccessType_representer(dumper, data):
    return dumper.represent_scalar(u'!MemoryAccessType', u'%s' % str(data), style='"')

yaml.add_representer(MemoryAccessType, MemoryAccessType_representer)

def MemoryAccessType_constructor(loader, node):
    value = loader.construct_scalar(node)
    return MemoryAccessType.from_str(value)

yaml.SafeLoader.add_constructor(u'!MemoryAccessType', MemoryAccessType_constructor)

class SafeYAMLObject(yaml.YAMLObject):
    yaml_loader = yaml.SafeLoader

class ValueBound(SafeYAMLObject):
    """Mirrors IGC::ValueBound from LlvmTypesMapping.h.
    A single bound value: either a literal uint32_t or a property extracted
    from the type of another argument/return.
    Literal 0 means 'unbounded' when used as a range bound.

    The 'index' field uses the same indexing as the intrinsic's type array:
      index 0  = return type
      index 1+ = argument types (argument N has index N+1)

    YAML forms:
      - literal int:   5
      - property ref:  !<ValueBound> { index: 1, extraction: !PropertyExtractionKind "VectorNumElements" }
    """
    yaml_tag = u'ValueBound'

    @classmethod
    def from_yaml(cls, loader, node):
        d = loader.construct_mapping(node, deep=True)
        return cls(**d)

    def __init__(self, value : int = None,
                 index : int = None,
                 extraction : PropertyExtractionKind = None):
        if index is not None and extraction is not None:
            # Property reference
            self.kind = 'property_ref'
            self.index = index
            self.extraction = extraction
        else:
            # Literal (0 = unbounded)
            self.kind = 'literal'
            self.value = value if value is not None else 0

    @property
    def is_literal(self):
        return self.kind == 'literal'

    @property
    def is_ref(self):
        return self.kind == 'property_ref'

    @property
    def is_unbounded(self):
        return self.is_literal and self.value == 0

    def __eq__(self, other):
        if not isinstance(other, ValueBound):
            return NotImplemented
        if self.kind != other.kind:
            return False
        if self.is_literal:
            return self.value == other.value
        if self.is_ref:
            return self.index == other.index and self.extraction == other.extraction
        return False

    def __lt__(self, other):
        if not isinstance(other, ValueBound):
            return NotImplemented
        kind_order = {'literal': 0, 'property_ref': 1}
        if self.kind != other.kind:
            return kind_order[self.kind] < kind_order[other.kind]
        if self.is_literal:
            return self.value < other.value
        if self.is_ref:
            if self.index != other.index:
                return self.index < other.index
            return self.extraction.value < other.extraction.value
        return False

    def __hash__(self):
        if self.is_literal:
            return hash(('literal', self.value))
        if self.is_ref:
            return hash(('property_ref', self.index, self.extraction))
        return 0

    def __repr__(self):
        if self.is_literal:
            return "ValueBound(value=%r)" % self.value
        if self.is_ref:
            return "ValueBound(index=%r, extraction=%r)" % (self.index, self.extraction)
        return "ValueBound()"

    def to_dict(self):
        if self.is_literal:
            return self.value
        if self.is_ref:
            return {"index": self.index, "extraction": str(self.extraction)}
        return 0

    @staticmethod
    def from_raw(raw):
        """Construct from a raw YAML value (int, dict, or ValueBound)."""
        if isinstance(raw, int):
            return ValueBound(value=raw)
        if isinstance(raw, ValueBound):
            return raw
        if isinstance(raw, dict):
            extraction = raw.get('extraction')
            if isinstance(extraction, str):
                extraction = PropertyExtractionKind.from_str(extraction)
            return ValueBound(index=raw['index'], extraction=extraction)
        raise TypeError("Cannot construct ValueBound from %r" % raw)

def ValueBound_representer(dumper, data):
    if data.is_literal:
        return dumper.represent_int(data.value)
    if data.is_ref:
        return dumper.represent_mapping(ValueBound.yaml_tag, {
            'index': data.index,
            'extraction': data.extraction
        })
    return dumper.represent_int(0)

yaml.add_representer(ValueBound, ValueBound_representer)

class ValueConstraint(SafeYAMLObject):
    """Mirrors IGC::ValueConstraint from LlvmTypesMapping.h.
    Describes an accepted range for a type property.
      - Both bounds literal-0  -> unconstrained (any value).
      - low == high (literal, != 0) -> exact match.
      - Otherwise -> range [low, high] (0 = open on that side).

    YAML forms:
      - exact int:        4    (shorthand for exact match)
      - exact ref:        !<ValueConstraint> { exact: !<ValueBound> {...} }
      - range:            !<ValueConstraint> { low: ..., high: ... }
      - unconstrained:    0    (shorthand)
    """
    yaml_tag = u'ValueConstraint'

    @classmethod
    def from_yaml(cls, loader, node):
        d = loader.construct_mapping(node, deep=True)
        return cls(**d)

    def __init__(self, low = None, high = None, exact = None):
        if exact is not None:
            b = ValueBound.from_raw(exact)
            self.low = b
            self.high = b
        else:
            self.low = ValueBound.from_raw(low) if low is not None else ValueBound(value=0)
            self.high = ValueBound.from_raw(high) if high is not None else ValueBound(value=0)

    @property
    def is_exact(self):
        return (self.low.is_literal and self.high.is_literal and
                self.low.value != 0 and self.low.value == self.high.value)

    @property
    def is_any(self):
        return self.low.is_unbounded and self.high.is_unbounded

    @property
    def is_range(self):
        return not self.is_exact and not self.is_any

    def __eq__(self, other):
        if not isinstance(other, ValueConstraint):
            return NotImplemented
        return self.low == other.low and self.high == other.high

    def __lt__(self, other):
        if not isinstance(other, ValueConstraint):
            return NotImplemented
        if self.low != other.low:
            return self.low < other.low
        return self.high < other.high

    def __hash__(self):
        return hash((self.low, self.high))

    def __repr__(self):
        if self.is_exact:
            return "ValueConstraint(exact=%r)" % self.low
        return "ValueConstraint(low=%r, high=%r)" % (self.low, self.high)

    def to_dict(self):
        if self.is_exact:
            return self.low.to_dict()
        return {"low": self.low.to_dict(), "high": self.high.to_dict()}

    @staticmethod
    def from_raw(raw):
        """Construct from a raw YAML value (int, list, dict, ValueBound, or ValueConstraint)."""
        if isinstance(raw, ValueConstraint):
            return raw
        if isinstance(raw, int):
            return ValueConstraint(exact=raw)
        if isinstance(raw, list):
            # [low, high]
            return ValueConstraint(low=raw[0], high=raw[1])
        if isinstance(raw, dict):
            if 'exact' in raw:
                return ValueConstraint(exact=raw['exact'])
            if 'low' in raw or 'high' in raw:
                return ValueConstraint(low=raw.get('low', 0), high=raw.get('high', 0))
            # Single property ref dict -> exact match on a property ref
            return ValueConstraint(exact=raw)
        raise TypeError("Cannot construct ValueConstraint from %r" % raw)

def _normalize_constraint_key(value):
    """Convert a constraint value (int, list, dict, ValueBound, or
    ValueConstraint) into a canonical, comparable and hashable form.

    Ordering among different kinds:
        int (kind 0)  <  list (kind 1)  <  dict (kind 2)
        <  ValueBound (kind 4)  <  ValueConstraint (kind 5)

    Within the same kind the natural ordering applies.
    """
    if isinstance(value, ValueConstraint):
        return (5, hash(value))
    if isinstance(value, ValueBound):
        return (4, hash(value))
    if isinstance(value, int):
        return (0, value)
    elif isinstance(value, list):
        return (1, tuple(
            _normalize_constraint_key(v) if not isinstance(v, int) else (0, v)
            for v in value
        ))
    elif isinstance(value, dict):
        return (2, tuple(sorted(
            (k, _normalize_constraint_key(v) if not isinstance(v, (int, str)) else v)
            for k, v in value.items()
        )))
    # Fallback: wrap in a string representation so we never crash.
    return (3, str(value))

class TypeDefinition(SafeYAMLObject):
    yaml_tag = u'TypeDefinition'
    # YAML construction may omit the optional extraction field.
    extraction = ReferenceExtractionType.NoExtraction

    def __init__(self, typeID : TypeID, bit_width : int  = 0, num_elements = 0,
                address_space : AddressSpace = AddressSpace.Undefined, internal_type = None,
                index : int = 0, internal_types = None,
                extraction : ReferenceExtractionType = ReferenceExtractionType.NoExtraction):
        self.ID = typeID
        if self.ID == TypeID.Integer:
            self.bit_width = bit_width
        elif self.ID == TypeID.Float:
            self.bit_width = bit_width
        elif self.ID == TypeID.Any:
            self.default_type = internal_type
        elif self.ID == TypeID.Vector:
            # num_elements can be:
            #   int          - exact literal (0 = any)
            #   [low, high]  - range (each side: int or {"arg_index":N, "extraction":...})
            #   dict         - property ref {"arg_index":N, "extraction":...}
            self.num_elements = num_elements
            self.element_type = internal_type
        elif self.ID == TypeID.Pointer:
            self.address_space = address_space
            self.pointed_type = internal_type
        elif self.ID == TypeID.Struct:
            self.member_types = internal_types
        elif self.ID == TypeID.Reference:
            self.index = index
            self.extraction = extraction
        elif self.ID == TypeID.TypeList:
            self.type_list = internal_types if internal_types else []

    def __str__(self):
        if self.ID == TypeID.Integer:
            if self.bit_width == 0:
                return "any_int"
            else:
                return "i{}".format(self.bit_width)
        elif self.ID == TypeID.Float:
            if self.bit_width == 0:
                return "any_float"
            else:
                return "f{}".format(self.bit_width)
        elif self.ID == TypeID.Any:
            if self.default_type:
                return "any_{}_".format(self.default_type)
            else:
                return "any"
        elif self.ID == TypeID.Vector:
            if self.element_type and self.num_elements:
                return "v{}_{}_".format(self.num_elements, self.element_type)
            elif self.element_type and self.num_elements == 0:
                return "v_{}_".format(self.element_type)
            elif not self.element_type and self.num_elements:
                return "v{}_any_".format(self.num_elements)
            else:
                return "any_vector"
        elif self.ID == TypeID.Pointer:
            addr_space = int(self.address_space)
            if addr_space >= 0 and self.pointed_type:
                return "p{}_{}_".format(addr_space, self.pointed_type)
            elif self.pointed_type and addr_space < 0:
                return "p_{}_".format(self.pointed_type)
            elif not self.pointed_type and addr_space <= 0:
                return "p{}_any_".format(addr_space)
            else:
                return "any_pointer"
        elif self.ID == TypeID.Struct:
            if len(self.member_types) > 0:
                return "s_{}_".format('-'.join([str(m) for m in self.member_types]))
            else:
                return "any_struct"
        elif self.ID == TypeID.Reference:
            if self.extraction != ReferenceExtractionType.NoExtraction:
                return "ref_{}_{}_".format(self.index, self.extraction)
            return "ref_{}_".format(self.index)
        elif self.ID == TypeID.TypeList:
            return "tl_{}_".format('__'.join([str(t) for t in self.type_list]))
        return "void"

    def __repr__(self):
        if self.ID == TypeID.Integer:
            return "%s(ID=%r, bit_width=%r)" % (
                self.__class__.__name__, self.ID, self.bit_width)
        elif self.ID == TypeID.Float:
            return "%s(ID=%r, bit_width=%r)" % (
                self.__class__.__name__, self.ID, self.bit_width)
        elif self.ID == TypeID.Any:
            return "%s(ID=%r, default_type=%r)" % (
                self.__class__.__name__, self.ID, self.default_type)
        elif self.ID == TypeID.Vector:
            return "%s(ID=%r, num_elements=%r, element_type=%r)" % (
                self.__class__.__name__, self.ID, self.num_elements, self.element_type)
        elif self.ID == TypeID.Pointer:
            return "%s(ID=%r, address_space=%r, pointed_type=%r)" % (
                self.__class__.__name__, self.ID, self.address_space, self.pointed_type)
        elif self.ID == TypeID.Struct:
            return "%s(ID=%r, member_types=%r)" % (
                self.__class__.__name__, self.ID, self.member_types)
        elif self.ID == TypeID.Reference:
            return "%s(ID=%r, index=%r, extraction=%r)" % (
                self.__class__.__name__, self.ID, self.index, self.extraction)
        elif self.ID == TypeID.TypeList:
            return "%s(ID=%r, type_list=%r)" % (
                self.__class__.__name__, self.ID, self.type_list)
        return "%s(ID=%r)" % (
            self.__class__.__name__, self.ID)

    def __eq__(self, other):
        if isinstance(other, TypeDefinition) and self.ID == other.ID:
            if self.ID == TypeID.Integer:
                return _normalize_constraint_key(self.bit_width) == _normalize_constraint_key(other.bit_width)
            elif self.ID == TypeID.Float:
                return _normalize_constraint_key(self.bit_width) == _normalize_constraint_key(other.bit_width)
            elif self.ID == TypeID.Any:
                return self.default_type == other.default_type
            elif self.ID == TypeID.Vector:
                return (_normalize_constraint_key(self.num_elements) == _normalize_constraint_key(other.num_elements) and
                        self.element_type == other.element_type)
            elif self.ID == TypeID.Pointer:
                return self.address_space == other.address_space and self.pointed_type == other.pointed_type
            elif self.ID == TypeID.Struct:
                return tuple(self.member_types) ==  tuple(other.member_types)
            elif self.ID == TypeID.Reference:
                return self.index == other.index and self.extraction == other.extraction
            elif self.ID == TypeID.TypeList:
                return tuple(self.type_list) == tuple(other.type_list)
            return True
        else:
            return False

    def __lt__(self, other):
        if isinstance(other, TypeDefinition) and self.ID == other.ID:
            if self.ID == TypeID.Integer:
                return _normalize_constraint_key(self.bit_width) < _normalize_constraint_key(other.bit_width)
            elif self.ID == TypeID.Float:
                return _normalize_constraint_key(self.bit_width) < _normalize_constraint_key(other.bit_width)
            elif self.ID == TypeID.Any:
                if self.default_type and other.default_type:
                    return self.default_type < other.default_type
                return not self.default_type
            elif self.ID == TypeID.Vector:
                if self.element_type != other.element_type:
                    return self.element_type < other.element_type
                return _normalize_constraint_key(self.num_elements) < _normalize_constraint_key(other.num_elements)
            elif self.ID == TypeID.Pointer:
                return int(self.address_space) < int(other.address_space) if int(self.address_space) != int(other.address_space) else self.pointed_type < other.pointed_type
            elif self.ID == TypeID.Struct:
                if len(self.member_types) == len(other.member_types):
                    diffrent_types = [(self.member_types[i], other.member_types[i]) for i in range(len(self.member_types))]
                    return diffrent_types[0][0] < diffrent_types[0][1]
                else:
                   return len(self.member_types) < len(other.member_types)
            elif self.ID == TypeID.Reference:
                if self.index != other.index:
                    return self.index < other.index
                return self.extraction.value < other.extraction.value
            elif self.ID == TypeID.TypeList:
                if len(self.type_list) == len(other.type_list):
                    for i in range(len(self.type_list)):
                        if self.type_list[i] != other.type_list[i]:
                            return self.type_list[i] < other.type_list[i]
                return len(self.type_list) < len(other.type_list)
            return True
        else:
            return self.ID.value < other.ID.value

    def __ne__(self, other):
        return not self.__eq__(other)

    def __hash__(self):
        if self.ID == TypeID.Integer:
            return hash((self.ID, _normalize_constraint_key(self.bit_width)))
        elif self.ID == TypeID.Float:
            return hash((self.ID, _normalize_constraint_key(self.bit_width)))
        elif self.ID == TypeID.Any:
            return hash((self.ID, self.default_type))
        elif self.ID == TypeID.Vector:
            return hash((self.ID, _normalize_constraint_key(self.num_elements), self.element_type))
        elif self.ID == TypeID.Pointer:
            return hash((self.ID, self.address_space, self.pointed_type))
        elif self.ID == TypeID.Struct:
            return hash((self.ID,  tuple(self.member_types)))
        elif self.ID == TypeID.Reference:
            return hash((self.ID, self.index, self.extraction))
        elif self.ID == TypeID.TypeList:
            return hash((self.ID, tuple(self.type_list)))
        elif self.ID == TypeID.Void:
            return hash((self.ID))
        else:
            assert(0)
            return 0

    def to_dict(self):
        if self.ID == TypeID.Integer:
            res = {
                "ID":  str(self.ID),
                "bit_width": self.bit_width
            }
        elif self.ID == TypeID.Float:
            res = {
                "ID":  str(self.ID),
                "bit_width": self.bit_width
            }
        elif self.ID == TypeID.Vector:
            res = {
                "ID":  str(self.ID),
                "num_elements": self.num_elements,
                "element_type": self.element_type.to_dict()
            }
        elif self.ID == TypeID.Pointer:
            res = {
                "ID":  str(self.ID),
                "address_space": str(self.address_space),
                "pointed_type": self.pointed_type.to_dict()
            }
        elif self.ID == TypeID.Struct:
            res = {
                "ID":  str(self.ID),
                "member_types": [ el.to_dict()for el in self.member_types ]
            }
        elif self.ID == TypeID.Reference:
            res = {
                "ID":  str(self.ID),
                "index": self.index,
                "extraction": str(getattr(self, 'extraction', ReferenceExtractionType.NoExtraction))
            }
        elif self.ID == TypeID.Void:
            res = {
                "ID":  str(self.ID)
            }
        elif self.ID == TypeID.Any:
            res = {
                "ID":  str(self.ID),
                "default_type": self.default_type.to_dict() if self.default_type != None else None
            }
        elif self.ID == TypeID.TypeList:
            res = {
                "ID":  str(self.ID),
                "type_list": [ el.to_dict() for el in self.type_list ]
            }
        return res

    @staticmethod
    def from_dict(json_dct : dict):
        ID = TypeID.from_str(json_dct['ID'])
        if ID == TypeID.Void:
            return TypeDefinition(ID)
        elif ID == TypeID.Integer:
            return TypeDefinition(ID, bit_width=json_dct['bit_width'])
        elif ID == TypeID.Float:
            return TypeDefinition(ID, bit_width=json_dct['bit_width'])
        elif ID == TypeID.Vector:
            internal_type = TypeDefinition.from_dict(json_dct['element_type'])
            num_elements = json_dct.get('num_elements', 0)
            return TypeDefinition(ID, num_elements=num_elements, internal_type=internal_type)
        elif ID == TypeID.Pointer:
            internal_type = TypeDefinition.from_dict(json_dct['pointed_type'])
            address_space = AddressSpace.from_str(json_dct['address_space'])
            return TypeDefinition(ID, address_space=address_space, internal_type=internal_type)
        elif ID == TypeID.Struct:
            member_types = [TypeDefinition.from_dict(el) for el in json_dct['member_types']]
            return TypeDefinition(ID, internal_types=member_types)
        elif ID == TypeID.Reference:
            extraction = ReferenceExtractionType.NoExtraction
            if 'extraction' in json_dct:
                extraction = ReferenceExtractionType.from_str(json_dct['extraction'])
            return TypeDefinition(ID, index=json_dct['index'], extraction=extraction)
        elif ID == TypeID.Any:
            internal_type = TypeDefinition.from_dict(json_dct['default_type']) if json_dct['default_type'] else None
            return TypeDefinition(ID, internal_type=internal_type)
        elif ID == TypeID.TypeList:
            type_list = [TypeDefinition.from_dict(el) for el in json_dct['type_list']]
            return TypeDefinition(ID, internal_types=type_list)

class EnumDefinition(SafeYAMLObject):
    """The C++ enum and the header that owns its declaration."""
    yaml_tag = u'EnumDefinition'

    @classmethod
    def from_yaml(cls, loader, node):
        return cls(**loader.construct_mapping(node, deep=True))

    def __init__(self, name: str, header: str):
        self.name = name
        self.header = header

    def to_dict(self):
        return dict(name=self.name, header=self.header)


class ArgumentDefinition(SafeYAMLObject):

    yaml_tag = u'ArgumentDefinition'

    @classmethod
    def from_yaml(cls, loader, node):
        arg_dict = loader.construct_mapping(node, deep=True)
        return cls(**arg_dict)

    def __init__(self, name : str, type_definition, comment : str, param_attr : ParamAttributeID = None, capture : str = None,
                 enum_type : Optional[EnumDefinition] = None, constant : bool = False, bitmask : bool = False):
        self.name = name
        self.enum_type = enum_type
        self.constant = constant
        self.bitmask = bitmask
        if isinstance(type_definition, list):
            self.type_definition = TypeDefinition(TypeID.TypeList, internal_types=type_definition)
        else:
            self.type_definition = type_definition
        self.comment = QuotedString(comment)
        self.capture = QuotedString(capture) if capture is not None else None
        if param_attr:
            self.param_attr = param_attr

    def __repr__(self):
        repr_str = "name=%r" % (self.name)
        repr_str += ", type_definition=%r" % (self.type_definition)
        repr_str += ", comment=%r" % (self.comment)
        repr_str += ", capture=%r" % (self.capture)
        if hasattr(self, 'param_attr'):
            repr_str += ", param_attr=%r" % str(self.param_attr)
        return "%s(%r)" % (
            self.__class__.__name__, repr_str)

    def to_dict(self):
        res =  {
            "name": self.name,
            "type_definition": self.type_definition.to_dict(),
            "comment": self.comment,
            "capture": self.capture
        }
        if hasattr(self, 'param_attr'):
            res["param_attr"] = str(self.param_attr)
        if self.enum_type is not None:
            res["enum_type"] = self.enum_type.to_dict()
        if self.constant:
            res["constant"] = self.constant
        if self.bitmask:
            res["bitmask"] = self.bitmask
        return res

    @staticmethod
    def from_dict(json_dct : dict):
        type_definition = TypeDefinition.from_dict(json_dct['type_definition'])
        return ArgumentDefinition(json_dct['name'], type_definition, json_dct['comment'], json_dct.get('param_attr'), json_dct.get('capture'),
                                  EnumDefinition(**json_dct['enum_type']) if json_dct.get('enum_type') else None,
                                  json_dct.get('constant', False), json_dct.get('bitmask', False))

class MemoryRestriction(SafeYAMLObject):

    yaml_tag = u'MemoryRestriction'

    @classmethod
    def from_yaml(cls, loader, node):
        arg_dict = loader.construct_mapping(node, deep=True)
        return cls(**arg_dict)

    def __init__(self, memory_location : Optional[MemoryLocation] = None,
                 memory_access : MemoryAccessType = MemoryAccessType['ModRef']):
        self.memory_location = memory_location
        self.memory_access = memory_access

    def __repr__(self):
        memory_loc_str = ("memory_location=%r, " % (self.memory_location)
                              if self.memory_location else ")"
                         )
        memory_acc_str = "memory_access=%r" % (self.memory_access)
        return "%s(%r%r)" % (self.__class__.__name__, memory_loc_str, memory_acc_str)

    def to_dict(self):
        res = {
            "memory_access": self.memory_access.__str__()
        }
        if self.memory_location != None:
            res["memory_location"] = self.memory_location.__str__()
        return res

    @staticmethod
    def from_dict(json_dct : dict):
        loc_entry = json_dct.get("memory_location")
        memory_location = MemoryLocation.from_str(loc_entry) if loc_entry else None
        acc_entry = json_dct.get("memory_access")
        if acc_entry != None:
            return MemoryRestriction(memory_location, MemoryAccessType.from_str(acc_entry))
        return MemoryRestriction(memory_location)

class ReturnDefinition(SafeYAMLObject):

    yaml_tag = u'ReturnDefinition'

    @classmethod
    def from_yaml(cls, loader, node):
        arg_dict = loader.construct_mapping(node, deep=True)
        return cls(**arg_dict)

    def __init__(self, type_definition, comment : str):
        if isinstance(type_definition, list):
            self.type_definition = TypeDefinition(TypeID.TypeList, internal_types=type_definition)
        else:
            self.type_definition = type_definition
        self.comment = QuotedString(comment)

    def __repr__(self):
        return "%s(type_definition=%r, comment=%r)" % (
            self.__class__.__name__, self.type_definition, self.comment)

    def to_dict(self):
        res =  {
            "type_definition": self.type_definition.to_dict(),
            "comment": self.comment
        }
        return res

    @staticmethod
    def from_dict(json_dct : dict):
        type_definition = TypeDefinition.from_dict(json_dct['type_definition'])
        return ReturnDefinition(type_definition, json_dct['comment'])

class IntrinsicDefinition(SafeYAMLObject):

    yaml_tag = u'IntrinsicDefinition'

    @classmethod
    def to_yaml(intrinsic_class, dumper, data):
        fields = dict(data.__dict__)
        return dumper.represent_mapping(intrinsic_class.yaml_tag, fields)

    AttributeSet = Set[Union[AttributeID
    ]]

    @classmethod
    def from_yaml(cls, loader, node):
        arg_dict = loader.construct_mapping(node, deep=True)
        res = cls(**arg_dict)
        return res

    def __init__(self, name : str, comment : str, return_definition : ReturnDefinition,
                 arguments : List[ArgumentDefinition], attributes : AttributeSet,
                 memory_effects : List[MemoryRestriction] = [ MemoryRestriction() ],
                 is_variadic : bool = False, family : Optional[str] = None):
        self.name = QuotedString(name)
        self.comment = QuotedString(comment)
        self.return_definition = return_definition
        self.arguments = arguments
        self.is_variadic = bool(is_variadic)
        self.family = family

        self.attributes = [attr for attr in attributes if isinstance(attr, AttributeID)]
        self.attributes = sorted(self.attributes, key=lambda x: x.__str__())

        if len(memory_effects) > 1:
            # TODO: To support LLVM 16-style memory effects per multiple locations,
            # we'll need to gather multiple MemoryRestriction entries into a
            # 'location <- access' dict.
            raise TypeError("Multiple MemoryRestriction entries cannot be supported"
                            "until IGC fully switches to LLVM 16")
        self.memory_effects = memory_effects

    def __repr__(self):
        fmt_string = "%s(name=%r, comment=%r, return_definition=%r, arguments=%r, attributes=%r"
        fmt_string += ", memory_effects=%r)"
        return fmt_string % (
            self.__class__.__name__, self.name, self.comment, self.return_definition,
            self.arguments,
            self.attributes,
            self.memory_effects)

    def to_dict(self):
        res = {
            "name": self.name,
            "comment": self.comment,
            "return_definition": self.return_definition.to_dict(),
            "arguments":[ el.to_dict() for el in self.arguments],
            "attributes": [str(el) for el in self.attributes],
            "memory_effects": [ el.to_dict() for el in self.memory_effects ],
            "is_variadic": self.is_variadic,
            "family": self.family,
        }
        return res

    @staticmethod
    def from_dict(json_dct : dict):
        return_definition = ReturnDefinition.from_dict(json_dct['return_definition'])
        arguments = []
        for arg in json_dct['arguments']:
            arguments.append(ArgumentDefinition.from_dict(arg))
        attributes = set(AttributeID.from_str(el) for el in json_dct['attributes'])
        memory_effects_entry = json_dct.get('memory_effects')
        memory_effects = (list(MemoryRestriction.from_dict(el) for el in memory_effects_entry)
                              if memory_effects_entry else []
                         )
        return IntrinsicDefinition(json_dct['name'], json_dct['comment'], return_definition,
                                   arguments,
                                   attributes
                                   , memory_effects,
                                   is_variadic=json_dct.get('is_variadic', False), family=json_dct.get('family'))

class PrimitiveArgumentDefinition(SafeYAMLObject):

    yaml_tag = u'PrimitiveArgumentDefinition'

    @classmethod
    def from_yaml(cls, loader, node):
        arg_dict = loader.construct_mapping(node, deep=True)
        return cls(**arg_dict)

    def __init__(self, name : str, comment : str):
        self.name = name
        self.comment = comment

    def __repr__(self):
        return "%s(name=%r, comment=%r)" % (
            self.__class__.__name__, self.name, self.comment)

    def to_dict(self):
        res = {
            "name": self.name.to_dict(),
            "comment": self.comment.to_dict()
        }
        return res

    @staticmethod
    def from_dict(json_dct : dict):
        return PrimitiveArgumentDefinition(json_dct['name'], json_dct['commnet'])

class IntrinsicPrimitive(SafeYAMLObject):

    yaml_tag = u'IntrinsicPrimitive'

    @classmethod
    def from_yaml(cls, loader, node):
        arg_dict = loader.construct_mapping(node, deep=True)
        return cls(**arg_dict)

    def __init__(self, name : str, comment : str, arguments : List[PrimitiveArgumentDefinition]):
        self.name = QuotedString(name)
        self.comment = QuotedString(comment)
        self.arguments = arguments

    def __repr__(self):
        return "%s(name=%r, comment=%r, arguments=%r)" % (
            self.__class__.__name__, self.name, self.comment, self.arguments)

    def to_dict(self):
        res = {
            "name": self.name,
            "comment": self.comment,
            "arguments":[ el.to_dict() for el in self.arguments]
        }
        return res

    @staticmethod
    def from_dict(json_dct : dict):
        arguments = []
        for arg in json_dct['arguments']:
            arguments.append(PrimitiveArgumentDefinition.from_dict(arg))
        return IntrinsicDefinition(json_dct['name'], json_dct['comment'], arguments)

class InternalGrammar(SafeYAMLObject):

    yaml_tag = u'InternalGrammar'

    @classmethod
    def from_yaml(cls, loader, node):
        return cls(**loader.construct_mapping(node, deep=True))

    def __init__(self, types : List[TypeDefinition], intrinsics : List[IntrinsicDefinition],
                 enums : Optional[List[EnumDefinition]] = None):
        self.types = types
        self.intrinsics = intrinsics
        self.enums = enums or []

    def __repr__(self):
        return "%s(types=%r, intrinsics=%r)" % (
            self.__class__.__name__, self.types, self.intrinsics)

    def to_dict(self):
        res = {
            "types": [ el.to_dict() for el in self.types ],
            "intrinsics": [ el.to_dict() for el in self.intrinsics ],
            "enums": [ el.to_dict() for el in self.enums ]
        }
        return res

    @staticmethod
    def from_dict(json_dct : dict):
        types = []
        for arg in json_dct['types']:
            types.append(TypeDefinition.from_dict(arg))
        intrinsics = []
        for arg in json_dct['intrinsics']:
            intrinsics.append(IntrinsicDefinition.from_dict(arg))
        enums = [EnumDefinition(**item) for item in json_dct.get("enums", [])]
        return InternalGrammar(types, intrinsics, enums)

if __name__ == '__main__':
    import sys
    import argparse
    from Intrinsic_utils import *
    import json

    def main(args):
        parser = argparse.ArgumentParser(description='Recreate a file with IGC intrinsic definitions.')
        parser.add_argument("input", help="the source path to the file with intrinsic defintions")
        parser.add_argument('--input_format',
                    default='yaml',
                    choices=['yaml', 'json'],
                    help='the data representation format of the input')
        parser.add_argument('--output_format',
                    default='yaml',
                    choices=['yaml', 'json'],
                    help='the data representation format of the output')
        parser.add_argument("--output", help="the destination path for the file with intrinsic definitions",
                        type=str)
        parser.add_argument("-v", "--verbose", help="print intrinsic definitions in the current IGC format to the console",
                        action="store_true")
        parser.add_argument("-l", "--license_header", help="attaches a license header to the output file",
                        action="store_true")

        args = parser.parse_args(args[1:])

        with open(args.input) as f:
            try:
                if args.input_format == 'json':
                    internal_grammar = InternalGrammar.from_dict(json.load(f))

                else:
                    internal_grammar = yaml.safe_load(f)
            except Exception as err:
                print("Error on loading data from: {}\n{}".format(args.input, err))

        if args.output_format == 'json':
            text = json.dumps(internal_grammar.to_dict(), indent=2)
        else:
            text = yaml.dump(internal_grammar, default_flow_style = False, allow_unicode = True, encoding = None,
                        sort_keys = False, indent=4)

        if args.verbose:
            print(text)

        if args.output:
            if args.license_header:
                template_lookup = TemplateLookup(directories=[r'.'])
                template = Template(filename=r'templates/intrinsic_definition.mako',
                                    lookup=template_lookup)
                output_file_path = args.output
                write_to_file_using_template(output_file_path, template, content=text)
            else:
                with open(args.output, 'w') as f:
                    f.write(text)

    main(sys.argv)
