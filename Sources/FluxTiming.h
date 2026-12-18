#pragma once
#include <math.h>

// Prefer a whole number of refreshes per rendered frame. If the screen has
// not been identified yet, use a conservative 60 Hz until the next check.
static inline float FluxTargetFPS(int refresh, int conservingPower) {
    double hz = refresh > 0 ? refresh : 60;
    double limit = conservingPower ? 30 : 120;
    return (float)(hz / ceil(hz / limit));
}
