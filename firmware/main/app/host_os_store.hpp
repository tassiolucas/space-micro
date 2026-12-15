// SPDX-License-Identifier: MIT
// Persists the host OS setting (Mac/Windows) in NVS. Thin adapter: the decision logic is in agent_keymap.hpp.
#pragma once
#include "app/fallback_keymap.hpp"
namespace sm {
HostOs load_host_os();            // default_host_os when missing or invalid
void save_host_os(HostOs os);     // best effort; failures are logged
}
