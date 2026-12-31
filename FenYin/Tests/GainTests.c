#include "../Sources/Gain.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

int main(void) {
    FYGain a, b;
    FYInit(&a, 25, 48000);
    FYInit(&b, 100, 44100);
    float src[] = {1, -1, 0.125f, -0.125f};
    float dst[5] = {0, 0, 0, 0, 42};
    FYProcess(&a, src, dst, 2, 2);
    for (int i = 0; i < 4; ++i) assert(dst[i] == src[i] * .25f);
    assert(dst[4] == 42);
    FYProcess(&b, src, dst, 2, 2);
    assert(memcmp(src, dst, sizeof(src)) == 0);
    assert(FYLevel(250, false) == 100 && FYLevel(73, true) == 0);
    atomic_store(&a.percent, FYLevel(25, true));
    float last = .25f;
    for (int f = 0; f < 65; ++f) {
        FYProcess(&a, src, dst, 1, 2);
        assert(dst[0] <= last && last - dst[0] < .0042f);
        assert(dst[0] == -dst[1]);
        last = dst[0];
    }
    assert(last == 0 && b.current == 1);
    atomic_store(&a.percent, FYLevel(25, false));
    for (int f = 0; f < 65; ++f) FYProcess(&a, src, dst, 1, 1);
    assert(dst[0] == .25f);
    for (unsigned rate = 44100; rate <= 192000; rate *= 2) {
        FYInit(&a, 0, rate);
        for (unsigned i = 0; i < 101; i++) {
            atomic_store(&a.percent, i);
            for (unsigned n = 0; n < rate/200+2; n++) FYProcess(&a, src, dst, 1, 2);
            assert(fabsf(dst[0] - i/100.f) < 1e-6f && dst[1] == -dst[0]);
        }
    }
    puts("PASS: independent gains, stereo, mono, mute, restore, bounds and ramps");
}
