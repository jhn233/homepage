#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stdatomic.h>
#include <stddef.h>

_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "Audio callback needs lock-free integers");

typedef struct {
    _Atomic(unsigned) percent;
    float current;
    unsigned rampFrames;
    _Atomic(unsigned) callbacks;
    _Atomic(unsigned) invalid;
} FYGain;

static inline unsigned FYLevel(unsigned percent, bool muted) {
    return muted ? 0 : (percent > 100 ? 100 : percent);
}

static inline void FYInit(FYGain *g, unsigned percent, unsigned rate) {
    atomic_init(&g->percent, percent);
    atomic_init(&g->callbacks, 0);
    atomic_init(&g->invalid, 0);
    g->current = FYLevel(percent, false) / 100.f;
    g->rampFrames = rate >= 200 ? rate / 200 : 1;
}

// One gain value per frame across all channels. Never allocate or lock in the IOProc.
static inline void FYProcess(FYGain *g, const float *input, float *output,
                             size_t frames, unsigned channels) {
    const float target = FYLevel(atomic_load_explicit(&g->percent, memory_order_relaxed), false) / 100.f;
    const float step = 1.f / g->rampFrames;
    float value = g->current;
    for (size_t f = 0; f < frames; ++f) {
        if (value < target) value = target - value > step ? value + step : target;
        else if (value > target) value = value - target > step ? value - step : target;
        for (unsigned c = 0; c < channels; ++c) {
            *output++ = value == 0 ? 0 : value * *input;
            ++input;
        }
    }
    g->current = value;
}
