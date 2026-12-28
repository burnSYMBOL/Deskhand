// When to hold the battery where it is. Shared by the helper and the checks.
#pragma once
#include <stdbool.h>
// It charges up to the limit and then waits until the battery is 3 percent under it, so it isn't topped up over and over.
static inline bool dh_hold(bool holding, int percent, int limit, bool justPluggedIn) {
    if (limit >= 100) return false;
    if (percent >= limit) return true;
    return holding && !justPluggedIn && percent > limit - 3;
}
