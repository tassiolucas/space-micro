// SPDX-License-Identifier: MIT
// Persists the device settings kept in NVS: host OS (Mac/Windows) and the active profile. Thin adapter: the decision logic is in agent_keymap.hpp.
#pragma once
#include "app/fallback_keymap.hpp"
namespace sm {
HostOs load_host_os();            // default_host_os when missing or invalid
void save_host_os(HostOs os);     // best effort; failures are logged
uint8_t load_profile();           // 1..kProfileCount; kDefaultProfile when missing or invalid
void save_profile(uint8_t profile);  // best effort; failures are logged
}
