#ifndef TRENVOQ_WINDOWS_MANAGED_INVENTORY_H
#define TRENVOQ_WINDOWS_MANAGED_INVENTORY_H

#include "core/variant/dictionary.h"

namespace trenvoq_managed_inventory {
// Snapshot only. Neither an authenticated source eligibility decision nor a
// capability/lease. Native apply must re-identify and reverify its own inputs.
Dictionary scan_own_install();
}

#endif
