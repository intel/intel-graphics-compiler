/*========================== begin_copyright_notice ============================

Copyright (C) 2017-2021 Intel Corporation

SPDX-License-Identifier: MIT

============================= end_copyright_notice ===========================*/

#include "igc_regkeys.hpp"

#include <charconv>
#include <limits>
#include <string_view>
#include <utility>

namespace {
enum class UmdRegkeyType { Bool, Int, Uint, Enum, Bitmask, String };

struct UmdRegkeyDescriptor {
  std::string_view name;
  UmdRegkeyType type;
  std::string_view allowedValues;
};

#define UMD_REGKEY_TYPE_bool UmdRegkeyType::Bool
#define UMD_REGKEY_TYPE_int UmdRegkeyType::Int
#define UMD_REGKEY_TYPE_DWORD UmdRegkeyType::Uint
#define UMD_REGKEY_TYPE_debugString UmdRegkeyType::String
#define DECLARE_IGC_REGKEY(dataType, regkeyName, defaultValue, description, flagAvailability)
#define DECLARE_IGC_REGKEY_UMD(dataType, regkeyName, defaultValue, description, flagAvailability)                      \
  {#regkeyName, UMD_REGKEY_TYPE_##dataType, {}},
#define DECLARE_IGC_REGKEY_ENUM_UMD(regkeyName, defaultValue, description, values, flagAvailability)                   \
  {#regkeyName, UmdRegkeyType::Enum, values},
#define DECLARE_IGC_REGKEY_BITMASK_UMD(regkeyName, defaultValue, description, values, flagAvailability)                \
  {#regkeyName, UmdRegkeyType::Bitmask, values},
constexpr UmdRegkeyDescriptor UmdRegkeyDescriptors[] = {
    {{}, UmdRegkeyType::Uint, {}},
#include "igc_regkeys.h"
};
#undef DECLARE_IGC_REGKEY
#undef DECLARE_IGC_REGKEY_UMD
#undef DECLARE_IGC_REGKEY_ENUM_UMD
#undef DECLARE_IGC_REGKEY_BITMASK_UMD
#undef UMD_REGKEY_TYPE_bool
#undef UMD_REGKEY_TYPE_int
#undef UMD_REGKEY_TYPE_DWORD
#undef UMD_REGKEY_TYPE_debugString

thread_local const IGC::UmdRegkeyMap *CurrentUmdRegkeys = nullptr;

std::string_view trim(std::string_view value) {
  constexpr std::string_view Whitespace = " \t\r\n\v\f";
  const size_t first = value.find_first_not_of(Whitespace);
  if (first == std::string_view::npos)
    return {};
  return value.substr(first, value.find_last_not_of(Whitespace) - first + 1);
}

const UmdRegkeyDescriptor *findUmdRegkey(std::string_view name) {
  for (const UmdRegkeyDescriptor &descriptor : UmdRegkeyDescriptors) {
    if (descriptor.name == name)
      return &descriptor;
  }
  return nullptr;
}

bool parseUnsignedInteger(std::string_view text, uint32_t &value) {
  int base = 10;
  if (text.size() > 2 && text[0] == '0' && (text[1] == 'x' || text[1] == 'X')) {
    base = 16;
    text.remove_prefix(2);
  }
  if (text.empty())
    return false;

  auto result = std::from_chars(text.data(), text.data() + text.size(), value, base);
  return result.ec == std::errc() && result.ptr == text.data() + text.size();
}

bool parseSignedInteger(std::string_view text, int32_t &value) {
  const bool negative = !text.empty() && text.front() == '-';
  if (negative)
    text.remove_prefix(1);

  uint32_t magnitude = 0;
  if (!parseUnsignedInteger(text, magnitude))
    return false;

  constexpr uint32_t MaxNegativeMagnitude = uint32_t{1} << 31;
  if (negative) {
    if (magnitude > MaxNegativeMagnitude)
      return false;
    value = magnitude == MaxNegativeMagnitude ? std::numeric_limits<int32_t>::min() : -static_cast<int32_t>(magnitude);
    return true;
  }

  if (magnitude > static_cast<uint32_t>(std::numeric_limits<int32_t>::max()))
    return false;
  value = static_cast<int32_t>(magnitude);
  return true;
}

bool isAllowedEnumValue(std::string_view allowedValues, int32_t value) {
  while (!allowedValues.empty()) {
    const size_t separator = allowedValues.find(',');
    const std::string_view option = allowedValues.substr(0, separator);
    allowedValues = separator == std::string_view::npos ? std::string_view{} : allowedValues.substr(separator + 1);

    const size_t equal = option.rfind('=');
    if (equal == std::string_view::npos)
      continue;

    const std::string_view numericText = trim(option.substr(equal + 1));
    int32_t allowedValue = 0;
    if (parseSignedInteger(numericText, allowedValue) && allowedValue == value)
      return true;
  }
  return false;
}

bool parseUmdRegkeyValue(std::string_view text, const UmdRegkeyDescriptor &descriptor, IGC::UmdRegkeyValue &value) {
  if (descriptor.type == UmdRegkeyType::String) {
    if (text.size() >= sizeof(debugString) || text.find('\0') != std::string_view::npos)
      return false;
    value = std::string(text);
    return true;
  }

  if (text.empty())
    return false;

  if (descriptor.type == UmdRegkeyType::Int || descriptor.type == UmdRegkeyType::Enum) {
    int32_t signedValue = 0;
    if (!parseSignedInteger(text, signedValue))
      return false;
    if (descriptor.type == UmdRegkeyType::Enum && !isAllowedEnumValue(descriptor.allowedValues, signedValue))
      return false;
    value = static_cast<uint32_t>(signedValue);
    return true;
  }

  uint32_t unsignedValue = 0;
  if (!parseUnsignedInteger(text, unsignedValue))
    return false;
  if (descriptor.type == UmdRegkeyType::Bool && unsignedValue > 1)
    return false;
  value = unsignedValue;
  return true;
}
} // namespace

namespace IGC {
UmdRegkeyMap ParseUmdRegkeys(const char *options, size_t size) {
  UmdRegkeyMap parsedOptions;
  if (!options || size == 0 || size > MaxUmdRegkeyOptionsSize)
    return parsedOptions;

  size_t optionCount = 1;
  for (size_t index = 0; index < size; ++index) {
    if (options[index] == ',' && ++optionCount > MaxUmdRegkeyOptionCount)
      return parsedOptions;
  }

  std::string_view remaining(options, size);
  while (!remaining.empty()) {
    const size_t separator = remaining.find(',');
    const std::string_view assignment = remaining.substr(0, separator);
    remaining = separator == std::string_view::npos ? std::string_view{} : remaining.substr(separator + 1);

    const size_t equal = assignment.find('=');
    if (equal == std::string_view::npos)
      continue;

    const std::string_view name = trim(assignment.substr(0, equal));
    const std::string_view text = trim(assignment.substr(equal + 1));
    if (name.empty())
      continue;
    const UmdRegkeyDescriptor *descriptor = findUmdRegkey(name);
    if (!descriptor)
      continue;

    UmdRegkeyValue value;
    if (parseUmdRegkeyValue(text, *descriptor, value))
      parsedOptions[std::string(name)] = std::move(value);
  }
  return parsedOptions;
}

UmdRegkeyScope::UmdRegkeyScope(const char *rawOptions, size_t size)
    : options(ParseUmdRegkeys(rawOptions, size)), previous(CurrentUmdRegkeys) {
  CurrentUmdRegkeys = options.empty() ? nullptr : &options;
}

UmdRegkeyScope::~UmdRegkeyScope() { CurrentUmdRegkeys = previous; }

const UmdRegkeyMap *GetCurrentUmdRegkeys() { return CurrentUmdRegkeys; }
} // namespace IGC

#if defined(IGC_DEBUG_VARIABLES)

#include "common/LLVMWarningsPush.hpp"
#include <llvm/ADT/StringSwitch.h>
#include <llvm/Support/CommandLine.h>
#include "common/LLVMWarningsPop.hpp"
#include "common/igc_llvm_option_defaults.hpp"
#include "3d/common/iStdLib/File.h"
#include "secure_mem.h"
#include "secure_string.h"
#if !defined(IGC_FCL_BUILD)
#include "AdaptorCommon/customApi.hpp"
#endif
#include "llvmWrapper/ADT/StringRef.h"

#if defined(_WIN64) || defined(_WIN32)
#include <devguid.h>  // for GUID_DEVCLASS_DISPLAY
#include <initguid.h> // for DEVPKEY_*
#include <Devpkey.h>  // for DEVPKEY_*
#include <SetupAPI.h>
#include <Shlwapi.h>
#endif

#include <algorithm>
#include <bitset>
#include <chrono>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <list>
#include <mutex>
#include <optional>
#include <sstream>
#include <string_view>
#include <string>
#include <vector>
#include "Probe/Assertion.h"

// path for IGC registry keys
#define IGC_REGISTRY_KEY "SOFTWARE\\INTEL\\IGFX\\IGC"

IGCFlagsArray g_IGCFlagsArray = {{
#define DECLARE_IGC_REGKEY(dataType, regkeyName, defaultValue, description, flagAvailability)                          \
  IGCFlag((unsigned)defaultValue, #regkeyName, flagAvailability, IGCFlagType_##dataType),
#include "igc_regkeys.h"
#undef DECLARE_IGC_REGKEY
}};

#if defined(_WIN64) || defined(_WIN32)

DEVICE_INFO::DEVICE_INFO(DEVINST deviceInstance) {
  deviceID = 0;
  revisionID = 0;
  pciBus = 0;
  pciDevice = 0;
  pciFunction = 0;
  get_device_property(deviceInstance, CM_DRP_DEVICEDESC);
  get_device_property(deviceInstance, CM_DRP_COMPATIBLEIDS);
  get_device_property(deviceInstance, CM_DRP_DRIVER);
  get_device_property(deviceInstance, CM_DRP_LOCATION_INFORMATION);
}

void DEVICE_INFO::get_device_property(DEVINST deviceInstace, DWORD property) {
  wchar_t propertyData[MAX_PATH];
  DWORD propertyDataLength = 0;

  // First get the size of the data
  CONFIGRET status = CM_Get_DevNode_Registry_PropertyW(deviceInstace, property, NULL, NULL, &propertyDataLength, 0);

  // Then fetch the actual property data
  if (CR_BUFFER_SMALL == status) {
    status = CM_Get_DevNode_Registry_PropertyW(deviceInstace, property, NULL, &propertyData[0], &propertyDataLength, 0);
  }

  if (CR_SUCCESS == status) {
    // Convert from UTF-16 (wide char) to UTF-8
    DWORD convertedStringSize =
        WideCharToMultiByte(CP_UTF8, 0, &propertyData[0], sizeof(propertyData), NULL, 0, NULL, NULL);
    std::string propertyString(convertedStringSize, 0);
    WideCharToMultiByte(CP_UTF8, 0, &propertyData[0], sizeof(propertyData), &propertyString[0], convertedStringSize,
                        NULL, NULL);

    switch (property) {
    case CM_DRP_COMPATIBLEIDS:
      // PCI\VEN_8086&DEV_1912&REV_06
      sscanf_s(propertyString.c_str(), "PCI\\VEN_8086&DEV_%x&REV_%x", &deviceID, &revisionID);
      break;
    case CM_DRP_DEVICEDESC:
      // Intel(R) HD Graphics 530
      description = propertyString.c_str();
      break;
    case CM_DRP_DRIVER:
      // {4d36e968-e325-11ce-bfc1-08002be10318}\0001
      driverRegistryPath = propertyString.c_str();
      break;
    case CM_DRP_LOCATION_INFORMATION:
      // PCI bus 0, device 2, function 0
      sscanf_s(propertyString.c_str(), "PCI bus %u, device %u, function %u", &pciBus, &pciDevice, &pciFunction);
      break;
    }
  } else if (CR_NO_SUCH_VALUE == status) {
    IGC_ASSERT_MESSAGE(0, "No such property value");
  } else {
    IGC_ASSERT_MESSAGE(0, "Failed to get DevNode property");
  }
}

/********************************************************************************************/
/* Function: ConvertDoubleNullTermStringToVector                                            */
/*                                                                                          */
/* Converts a Unicode string with embedded null characters                                  */
/* into a vector of strings                                                                 */
/*                                                                                          */
/********************************************************************************************/
static void ConvertDoubleNullTermStringToVector(std::vector<wchar_t> &input_str,
                                                std::vector<std::wstring> &output_vec) {
  // Remove terminating null character to avoid adding empty string at the end
  input_str.resize(input_str.size() - 1);

  std::wstring str;
  std::for_each(input_str.cbegin(), input_str.cend(), [&](const wchar_t &w) {
    if (w != L'\0') {
      str += w;
    } else {
      output_vec.push_back(str);
      str = L"";
    }
  });
}

/*********************************************************************************************/
/* GetPropertyFromDevice                                                                     */
/*                                                                                           */
/* This function can be used to request a value of any device property.                      */
/* There are many types of properties values. Refer to devpkey.h for more details.           */
/* Function SetupDiGetDeviceProperty() inside GetPropertyFromDevice() fills a property value */
/* in a correct format, but always returns the value as a pointer to a string of bytes.      */
/* The string of bytes must be casted outside of the function GetPropertyFromDevice()        */
/* to get a value in a format suitable for the given type of property.                       */
/*                                                                                           */
/*********************************************************************************************/
static bool GetPropertyFromDevice(DEVINST devInst, const DEVPROPKEY &PropertyKey, std::vector<BYTE> &PropertyData) {
  unsigned long propertySize = 0;
  DEVPROPTYPE propertyType;

  // request a size, in bytes, required for a buffer in which property value will be stored.
  // CM_Get_DevNode_PropertyW() returns false and ERROR_INSUFFICIENT_BUFFER for the call
  CONFIGRET status = CM_Get_DevNode_PropertyW(devInst, &PropertyKey, &propertyType, NULL, &propertySize, 0);
  if (status != CR_BUFFER_SMALL) {
    IGC_ASSERT_MESSAGE(0, "CM_Get_DevNode_PropertyW() failed, status indicates error code");
    return false;
  }

  // allocate memory for the buffer
  PropertyData.clear();
  PropertyData.resize(propertySize, 0);

  // fill in the buffer with property value
  status = CM_Get_DevNode_PropertyW(devInst, &PropertyKey, &propertyType, &PropertyData[0], &propertySize, 0);
  if (status != CR_SUCCESS) {
    IGC_ASSERT_MESSAGE(0, "CM_Get_DevNode_PropertyW() failed, status indicates error code");
    PropertyData.clear();
    return false;
  }

  return true;
}

/********************************************************************************************/
/* ObtainDeviceInstance                                                                     */
/*                                                                                          */
/* Obtains a device instance for the Intel graphics adapter                                 */
/********************************************************************************************/
static HRESULT ObtainDeviceInstances(std::vector<DEVINST> *pDevInstances) {
  CONFIGRET cr = CR_SUCCESS;

  ULONG DeviceIDListSize = 0;
  std::vector<wchar_t> DeviceIDList;
  std::vector<std::wstring> Devices;
  std::wstring IntelDeviceID;
  wchar_t DisplayDevClassGUID[40];

  do {
    if (pDevInstances == nullptr) {
      cr = CR_INVALID_POINTER;
      break;
    }

    StringFromGUID2(GUID_DEVCLASS_DISPLAY, DisplayDevClassGUID, sizeof(DisplayDevClassGUID));

    do {
      DeviceIDListSize = 0;
      cr = CM_Get_Device_ID_List_SizeW(
          &DeviceIDListSize, DisplayDevClassGUID,
          CM_GETIDLIST_FILTER_CLASS); // we don't want to use CM_GETIDLIST_FILTER_PRESENT in order to support safe mode.
      if (cr != CR_SUCCESS) {
        break;
      }

      if (DeviceIDList.max_size() >= DeviceIDListSize && DeviceIDListSize > 0)
        DeviceIDList.resize(DeviceIDListSize);
      else {
        return E_ABORT;
      }

      cr =
          CM_Get_Device_ID_ListW(DisplayDevClassGUID, DeviceIDList.data(), DeviceIDListSize, CM_GETIDLIST_FILTER_CLASS);

    } while (cr == CR_BUFFER_SMALL);

    if (cr != CR_SUCCESS) {
      break;
    }

    ConvertDoubleNullTermStringToVector(DeviceIDList, Devices);

    for (auto device : Devices) {
      if ((device.find(L"VEN_8086") != std::wstring::npos) || (device.find(L"ven_8086") != std::wstring::npos)) {
        // Found an intel device, add it to the list
        DEVINST devInst;
        CONFIGRET crLocateDevNode =
            CM_Locate_DevNodeW(&devInst, const_cast<wchar_t *>(device.c_str()), CM_LOCATE_DEVNODE_NORMAL);
        if (crLocateDevNode == CR_NO_SUCH_DEVNODE) {
          // There can be many drivers on the system from past installs.
          // CR_NO_SUCH_DEVNODE is returned for drivers that don't match any devices.
          // It's ok to skip these.
          continue;
        } else {
          if (crLocateDevNode == CR_SUCCESS) {
            pDevInstances->push_back(devInst);
          }

          // Update the overall status
          cr |= crLocateDevNode;
        }
      }
    }

  } while (FALSE);

  return HRESULT_FROM_WIN32(CM_MapCrToWin32Err(cr, ERROR_FILE_NOT_FOUND));
}

/************************************************************************/
/* GetIntelDriverPaths                                                  */
/*                                                                      */
/* Build a list of Intel graphics driver installation paths.            */
/*                                                                      */
/************************************************************************/
static size_t GetIntelDriverPaths(std::vector<DEVINST> &drivers) {
  drivers.clear();
  HRESULT hr = ObtainDeviceInstances(&drivers);
  if (FAILED(hr)) {
    IGC_ASSERT_MESSAGE(0, "Failed to find any graphics device instances");
    return 0;
  }
  return drivers.size();
}

std::string getNewRegistryPath(DEVINST deviceInstance) {
  DEVICE_INFO devInfo(deviceInstance);
  return devInfo.driverRegistryPath;
}
#endif

/*****************************************************************************\
ReadIGCEnv
\*****************************************************************************/
static bool ReadIGCEnv(const char *pName, void *pValue, unsigned int size, IGCFlagType type) {
  if (pName != NULL) {
    const char nameTag[] = "IGC_";
    std::string pKey = std::string(nameTag) + std::string(pName);

    const char *envVal = getenv(pKey.c_str());

    if (envVal != NULL) {
      if (type != IGCFlagType_debugString && size >= sizeof(unsigned int)) {
        // Try integer conversion
        if (envVal[0] == '0' && std::tolower(envVal[1]) == 'b') {
          // Binary literals, like in C++14
          // Example: 0b0110'11'01
          std::string str(envVal + 2); // -> 0110'11'01
          // Remove optional C++14 digit separators and squeeze the result
          str.erase(std::remove(str.begin(), str.end(), '\''), str.end()); // -> 01101101
          std::size_t pos = 0;
          int val = std::stoi(str, &pos, 2);
          if (pos > 0 && pos == str.size()) {
            *reinterpret_cast<unsigned int *>(pValue) = static_cast<unsigned int>(val);
            return true;
          } else {
            // Like "0b", "0b1EFF", "0b''"
            IGC_ASSERT_MESSAGE(0, "Invalid binary literal.");
          }
        } else {
          char *pStopped = nullptr;
          unsigned int *puVal = (unsigned int *)pValue;
          *puVal = strtoul(envVal, &pStopped, 0);
          if (pStopped == envVal + std::strlen(envVal)) {
            return true;
          }
        }
      }

      // Just return the string
      strncpy_s((char *)pValue, size, envVal, size);

      return true;
    }
  }

  return false;
}

extern "C" bool ReadIGCRegistry(const char *pName, void *pValue, unsigned int size, IGCFlagType type) {
  // All platforms can retrieve settings from environment
  if (ReadIGCEnv(pName, pValue, size, type)) {
    return true;
  }

#if defined _WIN32
  LONG success = ERROR_SUCCESS;
  static std::vector<std::string> registrykeypaths;
  if (registrykeypaths.empty()) {
    registrykeypaths.push_back(IGC_REGISTRY_KEY);
    std::vector<DEVINST> drivers;
    std::list<std::string> registrypaths;
    GetIntelDriverPaths(drivers);
    for (auto driverInfo : drivers) {
      std::string driverStoreRegKeyPath = getNewRegistryPath(driverInfo);
      std::string registryKeyPath = "SYSTEM\\ControlSet001\\Control\\Class\\" + driverStoreRegKeyPath + "\\IGC";
      registrykeypaths.push_back(registryKeyPath);
    }
  }

  for (const std::string &registrykeypath : registrykeypaths) {
    HKEY uscKey;
    success = RegOpenKeyExA(HKEY_LOCAL_MACHINE, registrykeypath.c_str(), 0, KEY_READ, &uscKey);

    if (ERROR_SUCCESS == success) {
      DWORD dwSize = size;
      success = RegQueryValueExA(uscKey, pName, NULL, NULL, (LPBYTE)pValue, &dwSize);

      RegCloseKey(uscKey);
    }

    if (ERROR_SUCCESS == success) {
      return true;
    }
  }
#endif // defined _WIN32

  return false;
}

[[maybe_unused]] static const char *ConvertType(const char *flagType) {
  if (strcmp(flagType, "int") == 0)
    return "DWORD";
  else if (strcmp(flagType, "debugString") == 0)
    return "string";
  return flagType;
}

template <typename T> static std::string ConvertDefault(const std::string &Type, T Val, const std::string &ValStr) {
  if (Type == "bool") {
    return std::to_string(static_cast<bool>(Val) ? 1U : 0U);
  } else if (Type == "string") {
    if (Val == 0)
      return "";
    else if constexpr (std::is_convertible_v<T, std::string>)
      return Val;
  }
  return ValStr;
}

[[maybe_unused]] static std::string escapeXmlAttribute(std::string_view Text) {
  std::string Escaped;
  Escaped.reserve(Text.size());
  for (char C : Text) {
    switch (C) {
    case '&':
      Escaped += "&amp;";
      break;
    case '<':
      Escaped += "&lt;";
      break;
    case '>':
      Escaped += "&gt;";
      break;
    case '"':
      Escaped += "&quot;";
      break;
    default:
      Escaped += C;
    }
  }
  return Escaped;
}

static void DumpIGCRegistryKeyDefinitions(const char *registryKeyPath, const char *xmlPath) {
#ifdef _WIN32
  // Create the directory path
  iSTD::DirectoryCreate("C:\\Intel");
  iSTD::DirectoryCreate("C:\\Intel\\IGfx");
  iSTD::DirectoryCreate("C:\\Intel\\IGfx\\GfxRegistryManager");
  iSTD::DirectoryCreate("C:\\Intel\\IGfx\\GfxRegistryManager\\Keys");

  // Create the XML file to hold the debug variable definitions
  FILE *fp = fopen(xmlPath, "w");

  if (fp == NULL) {
    return;
  }

#define DECLARE_IGC_REGKEY(dataType, regkeyName, defaultValue, descriptionText, flagAvailability)                      \
  fprintf(fp, "    <Key name=\"%s\" type=\"%s\" location=\"%s\" default=\"%s\" description=\"%s\" />\n", #regkeyName,  \
          ConvertType(#dataType), registryKeyPath,                                                                     \
          escapeXmlAttribute(ConvertDefault(ConvertType(#dataType), defaultValue, #defaultValue)).c_str(),             \
          escapeXmlAttribute(descriptionText).c_str());
#define DECLARE_IGC_REGKEY_ENUM(regkeyName, defaultValue, description, values, flagAvailability)                       \
  DECLARE_IGC_REGKEY(enum, regkeyName, defaultValue, description "[VALUES]" values, flagAvailability)
#define DECLARE_IGC_REGKEY_BITMASK(regkeyName, defaultValue, description, values, flagAvailability)                    \
  DECLARE_IGC_REGKEY(bitmask, regkeyName, defaultValue, description "[VALUES]" values, flagAvailability)
#define DECLARE_IGC_GROUP(groupName)                                                                                   \
  if (!firstGroup) {                                                                                                   \
    fprintf(fp, "  </Group>\n");                                                                                       \
  }                                                                                                                    \
  firstGroup = false;                                                                                                  \
  fprintf(fp, "  <Group name=\"%s\">\n", escapeXmlAttribute(groupName).c_str());

  bool firstGroup = true;
  // Generate the XML
  fprintf(fp, "<RegistryKeys>\n");
#include "igc_regkeys.h"
  fprintf(fp, "  </Group>\n");
  fprintf(fp, "</RegistryKeys>\n");

  fclose(fp);
  fp = NULL;

#undef DECLARE_IGC_REGKEY
#undef DECLARE_IGC_GROUP
#undef DECLARE_IGC_REGKEY_ENUM
#undef DECLARE_IGC_REGKEY_BITMASK

#endif // _WIN32
}

void DumpIGCRegistryKeyDefinitions() {
  constexpr const char *registryKeyPath = "HKLM\\" IGC_REGISTRY_KEY;
  constexpr const char *xmlPath = "C:\\Intel\\IGfx\\GfxRegistryManager\\Keys\\IGC.xml";

  DumpIGCRegistryKeyDefinitions(registryKeyPath, xmlPath);
}

void DumpIGCRegistryKeyDefinitions3(const std::string &driverRegistryPath, unsigned long pciBus,
                                    unsigned long pciDevice, unsigned long pciFunction) {
  if (driverRegistryPath.empty()) {
    IGC_ASSERT_MESSAGE(0, "Failed to find the driver registry path, cannot create the debug variable XML file.");
    return;
  }

  const std::string registryKeyPath = "HKLM\\SYSTEM\\ControlSet001\\Control\\Class\\" + driverRegistryPath + "\\IGC";

  const std::string xmlPath = "C:\\Intel\\IGfx\\GfxRegistryManager\\Keys\\IGC." + std::to_string(pciBus) + "." +
                              std::to_string(pciDevice) + "." + std::to_string(pciFunction) + ".xml";

  DumpIGCRegistryKeyDefinitions(registryKeyPath.c_str(), xmlPath.c_str());
}

/// Function taken from LLVM CommandLine.cpp file
/// ParseCStringVector - Break INPUT up wherever one or more
/// whitespace characters are found, and store the resulting tokens in
/// OUTPUT. The tokens stored in OUTPUT are dynamically allocated
/// using strdup(), so it is the caller's responsibility to free()
/// them later.
///
static void ParseCStringVector(std::vector<char *> &OutputVector, const char *Input) {
  // Characters which will be treated as token separators:
  llvm::StringRef Delims = " \v\f\t\r\n";

  llvm::StringRef WorkStr(Input);
  while (!WorkStr.empty()) {
    // If the first character is a delimiter, strip them off.
    if (Delims.find(WorkStr[0]) != llvm::StringRef::npos) {
      size_t Pos = WorkStr.find_first_not_of(Delims);
      if (Pos == llvm::StringRef::npos)
        Pos = WorkStr.size();
      WorkStr = WorkStr.substr(Pos);
      continue;
    }

    // Find position of first delimiter.
    size_t Pos = WorkStr.find_first_of(Delims);
    if (Pos == llvm::StringRef::npos)
      Pos = WorkStr.size();

    // Everything from 0 to Pos is the next word to copy.
    char *NewStr = (char *)malloc(Pos + 1);
    memcpy_s(NewStr, Pos + 1, WorkStr.data(), Pos);
    NewStr[Pos] = 0;
    OutputVector.push_back(NewStr);

    WorkStr = WorkStr.substr(Pos);
  }
}

static void setRegkeyFromOption(const std::string &optionValue, const char *dataTypeName, const char *regkeyName,
                                void *pRegkeyVar, bool &isKeySet) {
  size_t sPos = optionValue.find(regkeyName);
  if (sPos == std::string::npos) {
    return;
  }
  size_t pos = sPos + std::strlen(regkeyName);
  pos = (pos < optionValue.size()) ? pos : std::string::npos;
  std::string vstring, exactNameStr;
  if (pos != std::string::npos && optionValue.at(pos) == '=') {
    // Get value for this option, ',' is a value separator.
    sPos = pos + 1;
    pos = optionValue.find(',', sPos);
    size_t len = (pos == std::string::npos) ? pos : (pos - sPos);
    vstring = optionValue.substr(sPos, len);
    exactNameStr = optionValue.substr(0, optionValue.find('='));
  }
  if (!exactNameStr.empty()) {
    bool reqKeysNotEqual = (exactNameStr.compare(regkeyName) != 0) ? true : false;
    if (reqKeysNotEqual)
      return;
  }

  bool isBool = (strcmp(dataTypeName, "bool") == 0);
  bool isInt = (strcmp(dataTypeName, "int") == 0) || (strcmp(dataTypeName, "DWORD") == 0);
  bool isString = (strcmp(dataTypeName, "debugString") == 0);
  if (isBool) {
    // ignore if there is no value
    if (vstring.size() == 1) {
      bool bval = (vstring.at(0) == '0') ? false : true;
      *((bool *)pRegkeyVar) = bval;
      isKeySet = true;
    }
  } else if (isInt) {
    // ignore if there is no value
    if (!vstring.empty()) {
      // assume vstring has the valid value!
      int intval;
      if (vstring.find("0x", 0) == std::string::npos)
        intval = stoi(vstring, nullptr, 10);
      else
        intval = stoi(vstring, nullptr, 16);
      *((int *)pRegkeyVar) = intval;
      isKeySet = true;
    }
  } else if (isString) {
    // ignore if there is no value
    if (!vstring.empty()) {
      char *s = (char *)pRegkeyVar;
      strcpy_s(s, sizeof(debugString), vstring.c_str());
      isKeySet = true;
    }
  }
}

static std::string ResolveOptionFilePath() {

#if defined(_WIN64) || defined(_WIN32)
  char path[256] = "c:\\Intel\\IGC\\debugFlags\\";
  std::string testFilename = std::string(path) + "testfile";
  HANDLE testFile =
      CreateFileA(testFilename.c_str(), GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_FLAG_DELETE_ON_CLOSE, NULL);
  if (testFile == INVALID_HANDLE_VALUE) {
    char temppath[256];
    if (GetTempPathA(sizeof(temppath), temppath) != 0) {
      sprintf_s(path, "%sIGC\\debugFlags\\", temppath);
    }
  } else {
    CloseHandle(testFile);
  }

  return path;
#else
  return "/tmp/IntelIGC/debugFlags/";
#endif
}

static const std::string &GetOptionFilePath() {
  static const std::string Path = ResolveOptionFilePath();
  return Path;
}

static const std::string GetOptionFile() {
  std::string fname = "Options.txt";
  return (GetOptionFilePath() + fname);
}

static std::optional<std::pair<HashRange::Type, llvm::StringRef>> parseHashType(llvm::StringRef line) {
  using namespace llvm;
  size_t Loc = line.find_first_of(':');
  if (Loc == StringRef::npos)
    return {};

  auto Ty = StringSwitch<std::optional<HashRange::Type>>(line.substr(0, Loc))
                .Case("asmhash", HashRange::Type::Asm)
                .Case("hash", HashRange::Type::Asm)
                .Case("psohash", HashRange::Type::Pso)
                .Case("pipelinehash", HashRange::Type::Pipeline)
                .Default({});
  if (!Ty)
    return {};

  return {std::make_pair(*Ty, line.substr(Loc + 1))};
}

static std::optional<std::pair<bool, llvm::StringRef>> detectEntryPoints(llvm::StringRef &line) {
  using namespace llvm;
  size_t Loc = line.find_first_of(':');
  if (Loc == StringRef::npos)
    return {};
  auto key = line.substr(0, Loc);

  bool isEntryPoint = false;
  if (key == "entry_point") {
    isEntryPoint = true;
  }

  return {std::make_pair(isEntryPoint, line.substr(Loc + 1))};
}

// parses this syntax:
// Each hash may be optionally prefixed with "0x" (e.g., 0xaaaaaaaaaaaaaaaa)
// asmhash:abcdabcdabcdabcd-ffffffffffffffff,aaaaaaaaaaaaaaaa
// psohash:abcdabcdabcdabcd-ffffffffffffffff,aaaaaaaaaaaaaaaa
// pipelinehash:abcdabcdabcdabcd-ffffffffffffffff,aaaaaaaaaaaaaaaa
// hash:  (deprecated alias for asmhash:)
static void ParseHashRange(llvm::StringRef line, std::vector<HashRange> &ranges) {
  using namespace llvm;
  auto Result = parseHashType(line);
  if (!Result)
    return;
  auto parseAsInt = [](StringRef S) {
    unsigned Radix = IGCLLVM::starts_with(S, "0x") ? 0 : 16;
    uint64_t Result;
    [[maybe_unused]] bool Err = S.getAsInteger(Radix, Result);
    IGC_ASSERT(!Err);
    return Result;
  };
  // re-initialize ranges
  ranges.clear();
  auto [HashType, vString] = *Result;
  do {
    auto [token, RHS] = vString.split(',');
    size_t dash = token.find('-');
    StringRef start = token.substr(0, dash);
    StringRef end = (dash == StringRef::npos) ? start : token.substr(dash + 1);
    HashRange range = {};
    range.start = parseAsInt(start);
    range.end = parseAsInt(end);
    range.Ty = HashType;
    ranges.push_back(range);
    vString = RHS;
  } while (!vString.empty());
}

// parses this syntax:
// each seperated by comma
// entry_point:MicropolyRasterize, CS
static void ParseEntryPoint(llvm::StringRef line, std::vector<EntryPoint> &entry_points) {
  auto Result = detectEntryPoints(line);
  if (!Result)
    return;
  auto [isEntryPoint, vString] = *Result;
  if (!isEntryPoint)
    return;
  // re-initialize entries
  entry_points.clear();
  do {
    auto [token, RHS] = vString.split(',');
    EntryPoint entry_point{};
    entry_point.entry_point_name = token.str();
    entry_points.push_back(std::move(entry_point));
    vString = RHS;
  } while (!vString.empty());
}

static void setIGCKeyOnHash(std::vector<HashRange> &hashes, const unsigned value, IGCFlag *var) {
  // hashes can be empty if the var is not set via Options.txt
  for (size_t i = 0; i < hashes.size(); i++) {
    var->hashes.push_back(hashes[i]);
    var->hashes.back().implied = true;
    var->hashes.back().m_Value = value;
  }
  var->isSet = true;
  var->m_Value = value;
}

static void setIGCKeyOnEntryPoints(std::vector<EntryPoint> &entry_points, const unsigned value, IGCFlag *var) {
  // hashes can be empty if the var is not set via Options.txt
  for (const auto &entry_point : entry_points) {
    var->entry_points.push_back(entry_point);
    var->entry_points.back().m_Value = value;
  }
  var->isSet = true;
  var->m_Value = value;
}

// Implicitly set the subkeys
static void setImpliedIGCKeys() {
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, DisableLLVMGenericOptimizations, true);
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, DisableCodeSinking, true);
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, EnableDeSSA, false);
  // disable now until we figure out the issue
  // IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, DisablePayloadCoalescing, true);
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, EnableVISANoSchedule, true);
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, DisableUniformAnalysis, true);
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, DisablePushConstant, true);
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, DisableConstantCoalescing, true);
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, DisableURBWriteMerge, true);
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, DisableCodeHoisting, true);
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, DisableEmptyBlockRemoval, true);
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, DisableSIMD32Slicing, true);
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, DisableCSEL, true);
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, DisableFlagOpt, true);
  IGC_SET_IMPLIED_REGKEY(DisableIGCOptimizations, 1, DisableScalarAtomics, true);

  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisablePayloadSinking, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisablePromoteToScratch, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableEarlyRemat, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableLateRemat, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableRTGlobalsKnownValues, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisablePreSplitOpts, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableInvariantLoad, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableRTStackOpts, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisablePrepareLoadsStores, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableRayTracingConstantCoalescing, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableMatchRegisterRegion, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableFuseContinuations, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableRaytracingIntrinsicAttributes, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableShaderFusion, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableExamineRayFlag, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableSpillReorder, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableCrossFillRemat, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisablePromoteContinuation, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableRTAliasAnalysis, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableRTFenceElision, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableRTMemDSE, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, RematThreshold, 0);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableDPSE, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableSWStackOffsetElision, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableInvalidateRTStackAfterLastRead, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableMergeAllocas, true);
  IGC_SET_IMPLIED_REGKEY(DisableRayTracingOptimizations, 1, DisableLoadAsFenceOpInRaytracing, true);

  IGC_SET_IMPLIED_REGKEY(ForceRTRetry, 1, RetryManagerFirstStateId, 1);

  IGC_SET_IMPLIED_REGKEY(DumpVISAASMToConsole, 1, EnableVISASlowpath, true);

  IGC_SET_IMPLIED_REGKEY(ShaderDumpEnableAll, 1, ShaderDumpEnable, true);
  IGC_SET_IMPLIED_REGKEY(ShaderDumpEnableAll, 1, EnableVISASlowpath, true);
  IGC_SET_IMPLIED_REGKEY(ShaderDumpEnable, 1, DumpLLVMIR, true);
  IGC_SET_IMPLIED_REGKEY(ShaderDumpEnable, 1, EnableCosDump, true);
  IGC_SET_IMPLIED_REGKEY(ShaderDumpEnable, 1, EnableVISAOutput, true);
  IGC_SET_IMPLIED_REGKEY(ShaderDumpEnable, 1, EnableVISABinary, true);
  IGC_SET_IMPLIED_REGKEY(ShaderDumpEnable, 1, EnableVISADumpCommonISA, true);
  IGC_SET_IMPLIED_REGKEY(ShaderDumpEnable, 1, EnableCapsDump, true);
  IGC_SET_IMPLIED_REGKEY(ShaderDumpEnable, 1, RayTracingDumpYaml, true);

  IGC_SET_IMPLIED_REGKEY(DumpTimeStatsPerPass, 1, DumpTimeStats, true);
  IGC_SET_IMPLIED_REGKEY(DumpTimeStatsCoarse, 1, DumpTimeStats, true);
#if !defined(IGC_FCL_BUILD)
  if (IGC_IS_FLAG_ENABLED(DumpTimeStatsPerPass) || IGC_IS_FLAG_ENABLED(DumpTimeStatsCoarse) ||
      IGC_IS_FLAG_ENABLED(DumpTimeStats)) {
    // Need to turn on this setting so per-shader .csv is generated
    IGC::Debug::SetDebugFlag(IGC::Debug::DebugFlag::TIME_STATS_PER_SHADER, true);
  }
#endif

  IGC_SET_IMPLIED_REGKEY(ForceOCLSIMDWidth, 32, EnableOCLSIMD32, true);
  IGC_SET_IMPLIED_REGKEY(ForceOCLSIMDWidth, 32, EnableOCLSIMD16, false);
  IGC_SET_IMPLIED_REGKEY(ForceOCLSIMDWidth, 16, EnableOCLSIMD32, false);
  IGC_SET_IMPLIED_REGKEY(ForceOCLSIMDWidth, 16, EnableOCLSIMD16, true);
  IGC_SET_IMPLIED_REGKEY(ForceOCLSIMDWidth, 8, EnableOCLSIMD32, false);
  IGC_SET_IMPLIED_REGKEY(ForceOCLSIMDWidth, 8, EnableOCLSIMD16, false);

  // Legacy alias for SupportEmitMoreMoviCases (IGC::TriboolFlag::Enabled).
  // EnableEmitMoreMoviCases used to be the only lever for movi promotion on every frontend.
  // After the more-movi refactor, it is no longer working on some API and AIL ability.
  // Map it onto the new key
  IGC_SET_IMPLIED_REGKEY(EnableEmitMoreMoviCases, 1, SupportEmitMoreMoviCases, 1);
}

void setImpliedRegkey(IGCFlag &name, const bool set, IGCFlag &subname, const unsigned subvalue) {
  if (set) {
    setIGCKeyOnHash(name.hashes, subvalue, &subname);
    setIGCKeyOnEntryPoints(name.entry_points, subvalue, &subname);
  }
}

static void declareIGCKey(const std::string &line, const char *dataType, const char *regkeyName,
                          std::vector<HashRange> &hashes, std::vector<EntryPoint> &entry_points, IGCFlag *regKey) {
  bool isSet = false;
  debugString value = {0};
  setRegkeyFromOption(line, dataType, regkeyName, &value, isSet);
  if (isSet && !hashes.empty()) {
    const std::ios_base::fmtflags coutFlags = std::cout.flags();
    std::cout << std::endl << "** hashes ";
    for (size_t i = 0; i < hashes.size(); i++) {
      memcpy_s(hashes[i].m_string, sizeof(value), value, sizeof(value));
      regKey->hashes.push_back(hashes[i]);
      if (hashes[i].end == hashes[i].start)
        std::cout << std::hex << std::showbase << hashes[i].start << ", ";
      else
        std::cout << std::hex << std::showbase << hashes[i].start << "-" << hashes[i].end << ", ";
    }
    std::cout.flags(coutFlags);
    std::cout << std::endl;

    std::cout << "** regkey " << line << std::endl;
    regKey->isSet = true;
    memcpy_s(regKey->m_string, sizeof(value), value, sizeof(value));
  }
  if (isSet && !entry_points.empty()) {
    std::cout << std::endl << "** entry point ";
    for (auto entry_point : entry_points) {
      strcpy_s(entry_point.m_string, sizeof(value), value);
      regKey->entry_points.push_back(entry_point);
      std::cout << entry_point.entry_point_name << ", ";
    }
    std::cout << std::endl;

    std::cout << "** regkey " << line << std::endl;
    regKey->isSet = true;
    memcpy_s(regKey->m_string, sizeof(value), value, sizeof(value));
  }
}

static void LoadDebugFlagsFromFile() {
  std::ifstream input(GetOptionFile());
  std::string line;
  std::vector<HashRange> hashes;
  std::vector<EntryPoint> entry_points;

  if (input.is_open())
    std::cout << std::endl << "** DebugFlags " << GetOptionFile() << " is opened" << std::endl;

  while (std::getline(input, line)) {
    if (line.empty() || line.front() == '#')
      continue;
    ParseHashRange(line, hashes);
    ParseEntryPoint(line, entry_points);
#define DECLARE_IGC_REGKEY(dataType, regkeyName, defaultValue, description, flagAvailability)                          \
  {                                                                                                                    \
    declareIGCKey(line, #dataType, #regkeyName, hashes, entry_points, &IGC_GET_REGKEY(regkeyName));                    \
  }
#include "igc_regkeys.h"
    DECLARE_IGC_REGKEY(bool, ShaderDumpEnable, false, "dump LLVM IR, visaasm, and GenISA", true)

#undef DECLARE_IGC_REGKEY
  }
  setImpliedIGCKeys();
}

static void LoadDebugFlagsFromString(const char *input) {
  if (!input || input[0] == '\0') {
    return;
  }
  std::istringstream istream(input);
  std::string line;
  std::vector<HashRange> hashes;
  std::vector<EntryPoint> entry_points;

  std::cout << std::endl << "** DebugFlags " << input << " is applied" << std::endl;

  while (std::getline(istream, line, ';')) {
    if (line.empty())
      continue;
    ParseHashRange(line, hashes);
    ParseEntryPoint(line, entry_points);
#define DECLARE_IGC_REGKEY(dataType, regkeyName, defaultValue, description, flagAvailability)                          \
  {                                                                                                                    \
    declareIGCKey(line, #dataType, #regkeyName, hashes, entry_points, &IGC_GET_REGKEY(regkeyName));                    \
  }
#include "igc_regkeys.h"
#undef DECLARE_IGC_REGKEY
  }
  setImpliedIGCKeys();
}

void appendToOptionsLogFile(std::string const &message) {
  static std::mutex LogMutex;
  std::lock_guard<std::mutex> Lock(LogMutex);
  std::string logPath = GetOptionFilePath();
  logPath.append("Options_log.txt");
  std::ofstream os(logPath.c_str(), std::ios::app);
  if (os.is_open()) {
    auto now = std::chrono::system_clock::now();
    auto now_time = std::chrono::system_clock::to_time_t(now);
    std::string stime = ctime(&now_time);
    std::replace(stime.begin(), stime.end(), '\n', '\t');
    os << stime << message << std::endl;
  }
  os.close();
}

static thread_local std::vector<std::string> g_CurrentEntryPointNames;

static thread_local ShaderHash g_CurrentShaderHash;
void SetCurrentDebugHash(const ShaderHash &hash) { g_CurrentShaderHash = hash; }
ShaderHash GetCurrentDebugHash() { return g_CurrentShaderHash; }

// ray tracing shader can have multiple access point
void SetCurrentEntryPoints(const std::vector<std::string> &entry_points) {
  g_CurrentEntryPointNames = entry_points;
}

std::vector<std::string> GetCurrentEntryPoints() {
  return g_CurrentEntryPointNames;
}

void ClearCurrentEntryPoints() {
  g_CurrentEntryPointNames.clear();
}


// Log each flag once per (pipeline hash, asm hash) per thread; trivially destructible to avoid TLS leaks.
namespace {
constexpr size_t NumIGCFlags = static_cast<size_t>(IGCFlagIndex::IGCFlagIndexCount);
struct HashLogState {
  unsigned long long AsmHash = 0;
  unsigned long long PipelineHash = 0;
  std::bitset<NumIGCFlags> Applied;
  std::bitset<NumIGCFlags> Warned;
};
} // namespace
static thread_local HashLogState g_HashLogState;

static HashLogState &getHashLogState() {
  HashLogState &State = g_HashLogState;
  const unsigned long long AsmHash = g_CurrentShaderHash.getAsmHash();
  const unsigned long long PipelineHash = g_CurrentShaderHash.getPipelineHash();
  if (State.AsmHash != AsmHash || State.PipelineHash != PipelineHash) {
    State.AsmHash = AsmHash;
    State.PipelineHash = PipelineHash;
    State.Applied.reset();
    State.Warned.reset();
  }
  return State;
}

static bool markFirstUse(std::bitset<NumIGCFlags> &Set, const IGCFlag &Flag) {
  const size_t Idx = static_cast<size_t>(&Flag - g_IGCFlagsArray.data());
  if (Idx >= NumIGCFlags)
    return true;
  if (Set[Idx])
    return false;
  Set[Idx] = true;
  return true;
}

SelectedIGCFlagValue SelectIGCFlagValue(const IGCFlag &flag) {
  if (flag.hashes.empty() && flag.entry_points.empty())
    return {true, flag.IsNumber() ? flag.m_Value : 0, flag.IsString() ? flag.m_string : ""};

  if (!flag.hashes.empty()) {
    HashLogState &LogState = getHashLogState();
    if (!g_CurrentShaderHash.is_set() && markFirstUse(LogState.Warned, flag)) {
      std::string msg =
          "Warning: hash not calculated yet; IGC_GET_FLAG_VALUE(" + std::string(flag.name) + ") returned default value";
      appendToOptionsLogFile(msg);
    }

    for (const auto &it : flag.hashes) {
      unsigned long long CurrHash = it.getHashVal(g_CurrentShaderHash);
      if (CurrHash >= it.start && CurrHash <= it.end) {
        if (!it.implied && markFirstUse(LogState.Applied, flag)) {
          std::ostringstream oss;
          oss << "[apply] pHash=0x" << std::hex << std::setfill('0') << std::setw(16)
              << g_CurrentShaderHash.getPipelineHash() << ", aHash=0x" << std::setw(16)
              << g_CurrentShaderHash.getAsmHash() << std::dec << ": " << flag.name << "=";
          if (flag.IsString()) {
            oss << it.m_string;
          } else {
            oss << it.m_Value;
          }
          appendToOptionsLogFile(oss.str());
        }
        return {true, flag.IsNumber() ? it.m_Value : 0, flag.IsString() ? it.m_string : ""};
      }
    }
  }

  if (flag.entry_points.empty())
    return {false, 0, ""};

  if (g_CurrentEntryPointNames.size() == 0)
  {
    std::string msg =
        "Warning: entry point not set yet; IGC_GET_FLAG_VALUE(" + std::string(flag.name) + ") returned default value";
    appendToOptionsLogFile(msg);
  }

  {
    // looping entry point recorded by regkey metadata
    for (const auto &it : flag.entry_points) {
      // looping each entry point of current shader
      for (std::string &CurrEntryPoint : g_CurrentEntryPointNames)
      {
        if (CurrEntryPoint == it.entry_point_name) {
          return {true, flag.IsNumber() ? it.m_Value : 0, flag.IsString() ? it.m_string : ""};
        }
      }
    }
  }
  return {false, 0, ""};
}

IGCFlag *FindIGCFlagByName(const char *name) {
  if (!name)
    return nullptr;

  for (IGCFlag &igcFlag : g_IGCFlagsArray) {
    if (strcmp(igcFlag.name, name) == 0) {
      return &igcFlag;
    }
  }
  return nullptr;
}

namespace {
// Shared by LoadRegistryKeys() and LoadIGCFlagsFromRegistryAndGetString(); both write
// g_IGCFlagsArray, so they must serialize on this single lock.
std::mutex g_loadFlagsMutex;
} // namespace

// Reads registry/env values into g_IGCFlagsArray exactly once per process.
// Caller must hold g_loadFlagsMutex.
static void LoadIGCFlagsFromRegistry(const std::string &options = "", bool *RegFlagNameError = nullptr) {
  // Guards LoadIGCFlagsFromRegistry() so the registry/env values are read into
  // g_IGCFlagsArray at most once per process.
  static bool registryLoaded = false;
  if (!registryLoaded) {
    registryLoaded = true;
    for (IGCFlag &igcFlag : g_IGCFlagsArray) {
      debugString value = {0};
      bool registryValueFound = ReadIGCRegistry(igcFlag.name, &value, sizeof(value), igcFlag.type);
      if (registryValueFound) {
        memcpy_s(igcFlag.m_string, sizeof(value), value, sizeof(value));
        igcFlag.isSet = true;
      }
    }
  }
}

static void LoadIGCFlagsFromOptionsString(const std::string_view &options, std::string *parseError) {
  std::string_view allSeparators = ", \v\f\t\r\n";

  for (IGCFlag &igcFlag : g_IGCFlagsArray) {
    std::string nameWithEqual = std::string(igcFlag.name) + "=";
    size_t foundName = options.find(nameWithEqual);
    if (foundName == std::string::npos)
      continue;

    if (!(foundName == 0 || allSeparators.find(options[foundName - 1]) != std::string::npos)) {
      // some keywords are a substring of another keywords
      // for example, "ControlKernelTotalSize" and "PrintControlKernelTotalSize"
      // so we need to check it and skip executing the keyword if it is not the expected one
      continue;
    }

    bool setError = false;
    std::string_view token = options.substr(foundName + nameWithEqual.size());

    // We do not use allSeparators here to allow us to match strings with whitespaces when igcFlag is string.
    size_t foundSeparator = token.find(",");
    if (foundSeparator != std::string::npos)
      token = token.substr(0, foundSeparator);

    if (igcFlag.IsNumber()) {
      // Try integer conversion
      unsigned parsedInt = 0;
      auto [intEndPtr, intError] = std::from_chars(token.data(), token.data() + token.size(), parsedInt);
      bool isValidInt = intError == std::errc();
      if (isValidInt) {
        igcFlag.m_Value = parsedInt;
        igcFlag.isSet = true;
      } else {
        std::string msg = "Failed to parse flag '" + std::string(igcFlag.name) + "' as an unsigned integer. Token: '" +
                          std::string(token) + "'\n";
        if (parseError)
          *parseError += msg;
        setError = true;
      }
    } else { // IsString
      size_t foundEqual = token.find('=');
      if (foundEqual != std::string::npos) {
        std::string msg = "Failed to parse flag '" + std::string(igcFlag.name) +
                          "', found an unexpected '=' character in token: '" + std::string(token) +
                          "'. Make sure to use comma , separator in igc_opts.\n";
        if (parseError)
          *parseError += msg;
        setError = true;
      }

      if (!setError && sizeof(igcFlag.m_string) <= token.size()) {
        std::string msg =
            "Failed to parse flag '" + std::string(igcFlag.name) + "' due to max length limit overflow.\n";
        if (parseError)
          *parseError += msg;
        setError = true;
      }

      if (!setError) {
        strncpy_s(igcFlag.m_string, sizeof(igcFlag.m_string), token.data(), token.size());
        igcFlag.isSet = true;
      }
    }
  }
}

[[maybe_unused]] static void PrintIGCFlags() {
  if (IGC_IS_FLAG_ENABLED(PrintDebugSettings)) {
    for (IGCFlag &igcFlag : g_IGCFlagsArray) {
      if (igcFlag.IsSetToNonDefaultValue()) {
        std::cout << igcFlag.name << " ";
        if (igcFlag.IsString())
          std::cout << igcFlag.m_string;
        else
          std::cout << igcFlag.m_Value;
        std::cout << '\n';
      }
    }
  }
}

/*****************************************************************************\

Function:
    InitializeRegKeys

Description:
    Initialize global-scoped registry variables

\*****************************************************************************/
void InitializeRegKeys() {
  static std::mutex loadFlags;
  static volatile bool flagsSet = false;
  std::lock_guard<std::mutex> lock(loadFlags);

  if (!flagsSet) {
    flagsSet = true;
    setImpliedIGCKeys();

    if (IGC_IS_FLAG_ENABLED(EnableDebugging)) {
      // DumpIGCRegistryKeyDefinitions();
      LoadDebugFlagsFromFile();
      LoadDebugFlagsFromString(IGC_GET_REGKEYSTRING(SelectiveHashOptions));
    }
    {
      std::vector<char *> args;
      args.push_back((char *)("IGC"));

      if (IGC_IS_FLAG_ENABLED(LLVMCommandLine))
        ParseCStringVector(args, IGC_GET_REGKEYSTRING(LLVMCommandLine));

      if (args.size() > 1)
        llvm::cl::ParseCommandLineOptions(args.size(), &args[0]);

      IGC::applyLLVMOptionDefaults();
    }

    setImpliedIGCKeys();
  }
}

static std::string ExtractIGCOptsFromOptions(const std::string &options, std::string *errorString) {
  std::string result;
  std::string_view remaining = options;
  while (!remaining.empty()) {
    std::size_t found = remaining.find("-igc_opts");
    if (found == std::string_view::npos)
      break;

    std::size_t firstQuote = remaining.find('\'', found);
    std::size_t secondQuote =
        (firstQuote != std::string_view::npos) ? remaining.find('\'', firstQuote + 1) : std::string_view::npos;
    if (firstQuote == std::string_view::npos || secondQuote == std::string_view::npos) {
      if (errorString)
        *errorString += "Missing single quotes for -igc_opts\n";
      break;
    }
    result += remaining.substr(firstQuote + 1, secondQuote - firstQuote - 1);
    result += ',';
    remaining = remaining.substr(secondQuote + 1);
  }
  return result;
}

// Get all keys that have been set explicitly with a non-default value
// This is used only to read  and use via IGC-NEO interfaces
void LoadIGCFlagsFromRegistryAndGetString(std::string &outToken) {
  std::lock_guard<std::mutex> lock(g_loadFlagsMutex);
  LoadIGCFlagsFromRegistry();
  GetKeysSetExplicitly(nullptr, &outToken);
}

void LoadRegistryKeys(const std::string &options, std::string *optionsParseError) {
  // only load the debug flags once before compiling to avoid any multi-threading issue
  // g_loadFlagsMutex is shared with LoadIGCFlagsFromRegistryAndGetString() on purpose:
  // both write g_IGCFlagsArray, so they must serialize on the same lock.
  static volatile bool flagsSet = false;
  std::lock_guard<std::mutex> lock(g_loadFlagsMutex);

  if (!flagsSet) {
    flagsSet = true;
    LoadIGCFlagsFromRegistry();

    std::string igcOpts = ExtractIGCOptsFromOptions(options, optionsParseError);
    if (!igcOpts.empty()) {
      LoadIGCFlagsFromOptionsString(igcOpts, optionsParseError);
    }

#if !defined(IGC_FCL_BUILD)
    PrintIGCFlags();
#endif
    InitializeRegKeys();
  }
}

// Get all keys that have been set explicitly with a non-default value. Return
// all of them via arguments:
//     KeyValuePairs:
//          key0   value0
//          key1   value1
//          ......
//     OptionsKeys:
//          key0=value0,key1=value1,...
// Note OptionsKeys is used in igcstandalone's -option.
void GetKeysSetExplicitly(std::string *KeyValuePairs, std::string *OptionKeys) {
  if (!KeyValuePairs && !OptionKeys)
    return;

  std::stringstream pairs;
  std::stringstream optionkeys;
  bool isFirst = true;

  for (IGCFlag &igcFlag : g_IGCFlagsArray) {
    if (!igcFlag.IsSetToNonDefaultValue()) {
      continue;
    }
    const char *key = igcFlag.name;

    // Ignore some dump keys
    if (strcmp("ShaderDumpEnableAll", key) == 0 || strcmp("ShaderDumpEnable", key) == 0 ||
        strcmp("ShaderDumpRegexFilter", key) == 0 || strcmp("DumpToCurrentDir", key) == 0 ||
        strcmp("EnableCosDump", key) == 0 || strcmp("DumpToCustomDir", key) == 0 ||
        strcmp("ShaderDumpCollisionMode", key) == 0 ||
        strcmp("EnableDxbcDump", key) == 0 || strcmp("EnableDxAsmDump", key) == 0) {
      continue;
    }

    pairs << "    " << key << "    ";
    if (!isFirst) {
      optionkeys << ",";
    }
    optionkeys << key << "=";

    if (igcFlag.IsString()) {
      pairs << igcFlag.m_string;
      optionkeys << igcFlag.m_string;
    } else {
      pairs << igcFlag.m_Value;
      optionkeys << igcFlag.m_Value;
    }

    pairs << "\n";
    isFirst = false;
  }

  if (isFirst) {
    // No key set
    return;
  }

  if (KeyValuePairs) {
    *KeyValuePairs = pairs.str();
  }
  if (OptionKeys) {
    *OptionKeys = optionkeys.str();
  }
}
#endif
