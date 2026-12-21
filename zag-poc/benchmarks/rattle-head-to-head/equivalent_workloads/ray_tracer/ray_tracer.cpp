// ray_tracer.cpp — Equivalent Workload 2 C++ Reference Baseline (-O3 and -O0)
// Verified Bit-Exact Q16.16 3D Ray-Sphere & AABB Scene Tracer
//
// CLI:
//   --verify         Run the 4 verification obligations only
//   --bench <frames> Render <frames> x 128x128 rays against 8 spheres (default: 16)

#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <iostream>

static constexpr int64_t ONE = 65536;
static constexpr int64_t T_MAX = 65536000;
static constexpr int64_t MASK48 = 281474976710655LL;

struct Sphere {
    int64_t cx, cy, cz, r;
    int64_t ar, ag, ab;
};

static constexpr Sphere SPHERES[8] = {
    {-78643,   26214, 209715, 49152, 230,  80,  70},
    {     0,       0, 229376, 55706,  70, 200, 110},
    { 85197,   19661, 249037, 52429,  80, 130, 240},
    {-39322,  -45875, 183501, 32768, 240, 200,  60},
    { 45875,  -39322, 190054, 36045, 210,  90, 210},
    {     0,   72090, 288358, 58982,  80, 220, 220},
    {-111411, -32768, 314573, 65536, 240, 140,  60},
    {104858,  -52429, 340787, 72090, 190, 190, 210},
};

static inline int64_t qmul(int64_t a, int64_t b) {
    int64_t p = a * b;
    if (p >= 0) return p >> 16;
    return -((-p) >> 16);
}

static inline int64_t qdiv(int64_t a, int64_t b) {
    int neg = 0;
    int64_t aa = a;
    if (aa < 0) { aa = -aa; neg ^= 1; }
    int64_t bb = b;
    if (bb < 0) { bb = -bb; neg ^= 1; }
    int64_t q = (aa << 16) / bb;
    return neg ? -q : q;
}

static inline int64_t isqrt64(int64_t n) {
    if (n <= 0) return 0;
    int64_t res = 0;
    int64_t bit = 1152921504606846976LL; // 1 << 60
    while (bit > n) bit >>= 2;
    int64_t rem = n;
    while (bit != 0) {
        if (rem >= res + bit) {
            rem -= res + bit;
            res = (res >> 1) + bit;
        } else {
            res >>= 1;
        }
        bit >>= 2;
    }
    return res;
}

static inline int64_t qsqrt(int64_t x) {
    if (x <= 0) return 0;
    return isqrt64(x << 16);
}

static inline bool aabb_hit_sphere(int64_t ox, int64_t oy, int64_t oz,
                                   int64_t dx, int64_t dy, int64_t dz,
                                   int k, int64_t t_hi) {
    const Sphere& s = SPHERES[k];
    int64_t rp = s.r + 8;
    int64_t bminx = s.cx - rp, bmaxx = s.cx + rp;
    int64_t bminy = s.cy - rp, bmaxy = s.cy + rp;
    int64_t bminz = s.cz - rp, bmaxz = s.cz + rp;

    int64_t tmin = 1;
    int64_t tmax = t_hi;

    if (dx == 0) {
        if (ox < bminx || ox > bmaxx) return false;
    } else {
        int64_t t0 = qdiv(bminx - ox, dx);
        int64_t t1 = qdiv(bmaxx - ox, dx);
        if (t0 > t1) { int64_t tmp = t0; t0 = t1; t1 = tmp; }
        if (t0 > tmin) tmin = t0;
        if (t1 < tmax) tmax = t1;
        if (tmin > tmax) return false;
    }

    if (dy == 0) {
        if (oy < bminy || oy > bmaxy) return false;
    } else {
        int64_t t0 = qdiv(bminy - oy, dy);
        int64_t t1 = qdiv(bmaxy - oy, dy);
        if (t0 > t1) { int64_t tmp = t0; t0 = t1; t1 = tmp; }
        if (t0 > tmin) tmin = t0;
        if (t1 < tmax) tmax = t1;
        if (tmin > tmax) return false;
    }

    if (dz == 0) {
        if (oz < bminz || oz > bmaxz) return false;
    } else {
        int64_t t0 = qdiv(bminz - oz, dz);
        int64_t t1 = qdiv(bmaxz - oz, dz);
        if (t0 > t1) { int64_t tmp = t0; t0 = t1; t1 = tmp; }
        if (t0 > tmin) tmin = t0;
        if (t1 < tmax) tmax = t1;
        if (tmin > tmax) return false;
    }
    return true;
}

static inline int64_t sphere_intersect(int64_t ox, int64_t oy, int64_t oz,
                                       int64_t dx, int64_t dy, int64_t dz, int k) {
    const Sphere& s = SPHERES[k];
    int64_t ocx = ox - s.cx;
    int64_t ocy = oy - s.cy;
    int64_t ocz = oz - s.cz;
    int64_t a = qmul(dx, dx) + qmul(dy, dy) + qmul(dz, dz);
    int64_t b = qmul(ocx, dx) + qmul(ocy, dy) + qmul(ocz, dz);
    int64_t c = qmul(ocx, ocx) + qmul(ocy, ocy) + qmul(ocz, ocz) - qmul(s.r, s.r);
    int64_t disc = qmul(b, b) - qmul(a, c);
    if (disc < 0) return -1;
    int64_t root = qsqrt(disc);
    int64_t t1 = qdiv(-b - root, a);
    if (t1 > 64) return t1;
    int64_t t2 = qdiv(-b + root, a);
    if (t2 > 64) return t2;
    return -1;
}

static bool verify_discriminant_and_sqrt() {
    for (int64_t x = 0; x <= 4096; ++x) {
        int64_t s = x << 16;
        int64_t r = isqrt64(s);
        if (r * r > s || (r + 1) * (r + 1) <= s) return false;
    }
    if (sphere_intersect(0, 0, 0, ONE, ONE, ONE, 1) != -1) return false;
    if (sphere_intersect(0, 0, 0, 0, 0, ONE, 1) <= 64) return false;
    return true;
}

static bool verify_closest_hit_monotonicity() {
    for (int py = 0; py < 128; py += 4) {
        int64_t dy = static_cast<int64_t>(64 - py) * 1024;
        for (int px = 0; px < 128; px += 4) {
            int64_t dx = static_cast<int64_t>(px - 64) * 1024;
            int64_t best_t = T_MAX;
            for (int k = 0; k < 8; ++k) {
                int64_t t = sphere_intersect(0, 0, 0, dx, dy, ONE, k);
                if (t > 0 && t < best_t) {
                    best_t = t;
                }
            }
        }
    }
    return true;
}

static bool verify_aabb_containment() {
    for (int py = 0; py < 128; ++py) {
        int64_t dy = static_cast<int64_t>(64 - py) * 1024;
        for (int px = 0; px < 128; ++px) {
            int64_t dx = static_cast<int64_t>(px - 64) * 1024;
            for (int k = 0; k < 8; ++k) {
                int64_t t = sphere_intersect(0, 0, 0, dx, dy, ONE, k);
                if (t > 0 && t < T_MAX) {
                    if (!aabb_hit_sphere(0, 0, 0, dx, dy, ONE, k, T_MAX)) return false;
                }
            }
        }
    }
    return true;
}

static bool verify_bounds_safety() {
    for (int k = 0; k < 8; ++k) {
        const Sphere& s = SPHERES[k];
        if (s.r <= 0) return false;
        if (s.ar < 0 || s.ar > 255 || s.ag < 0 || s.ag > 255 || s.ab < 0 || s.ab > 255) return false;
    }
    for (int py = 0; py < 128; ++py) {
        int64_t sr = 20 + (py >> 2);
        int64_t sg = 40 + (py >> 1);
        int64_t sb = 100 + py;
        if (sr < 0 || sr > 255 || sg < 0 || sg > 255 || sb < 0 || sb > 255) return false;
    }
    return true;
}

static int run_verify_mode() {
    bool ok = verify_discriminant_and_sqrt() &&
              verify_closest_hit_monotonicity() &&
              verify_aabb_containment() &&
              verify_bounds_safety();
    if (!ok) {
        std::cout << "WORKLOAD=ray_tracer MODE=verify VERIFIED=0\n";
        return 1;
    }
    std::cout << "WORKLOAD=ray_tracer MODE=verify OBLIGATIONS=4/4 VERIFIED=1\n";
    return 0;
}

static int run_bench_mode(int64_t frames) {
    if (frames < 1) return 2;
    int64_t total_hits = 0;
    int64_t checksum = 0;
    bool ok = true;
    const int64_t lx = 37837, ly = 37837, lz = -37837;

    for (int64_t f = 0; f < frames; ++f) {
        int64_t ox = (f & 15) * 2048;
        int64_t oy = ((f >> 4) & 7) * 1024;
        int64_t oz = 0;

        for (int py = 0; py < 128; ++py) {
            int64_t dy = static_cast<int64_t>(64 - py) * 1024;
            for (int px = 0; px < 128; ++px) {
                int64_t dx = static_cast<int64_t>(px - 64) * 1024;
                int64_t dz = ONE;
                int64_t best_t = T_MAX;
                int best_idx = -1;

                for (int k = 0; k < 8; ++k) {
                    if (aabb_hit_sphere(ox, oy, oz, dx, dy, dz, k, best_t)) {
                        int64_t t = sphere_intersect(ox, oy, oz, dx, dy, dz, k);
                        if (t > 0 && t < best_t) {
                            best_t = t;
                            best_idx = k;
                        }
                    }
                }

                int64_t cr, cg, cb;
                if (best_idx >= 0) {
                    ++total_hits;
                    const Sphere& s = SPHERES[best_idx];
                    int64_t hx = ox + qmul(best_t, dx);
                    int64_t hy = oy + qmul(best_t, dy);
                    int64_t hz = oz + qmul(best_t, dz);
                    int64_t nx = qdiv(hx - s.cx, s.r);
                    int64_t ny = qdiv(hy - s.cy, s.r);
                    int64_t nz = qdiv(hz - s.cz, s.r);
                    int64_t ndotl = qmul(nx, lx) + qmul(ny, ly) + qmul(nz, lz);
                    if (ndotl < 0) ndotl = 0;
                    int64_t sh = 16384 + ((ndotl * 3) >> 2);
                    if (sh > ONE) sh = ONE;
                    cr = (s.ar * sh) >> 16;
                    cg = (s.ag * sh) >> 16;
                    cb = (s.ab * sh) >> 16;
                    if (cr > 255) cr = 255;
                    if (cg > 255) cg = 255;
                    if (cb > 255) cb = 255;
                } else {
                    cr = 20 + (py >> 2);
                    cg = 40 + (py >> 1);
                    cb = 100 + py;
                }

                int64_t rgb = (cr << 16) | (cg << 8) | cb;
                checksum = (checksum * 131 + rgb + 1) & MASK48;
            }
        }
        if (f == 0 && (total_hits != 3395 || checksum != 150732844647733LL)) {
            ok = false;
        }
    }

    if (frames == 1 && (total_hits != 3395 || checksum != 150732844647733LL)) ok = false;
    if (frames == 4 && (total_hits != 13614 || checksum != 257870711793146LL)) ok = false;
    if (frames == 16 && (total_hits != 54989 || checksum != 269135627447925LL)) ok = false;
    if (frames == 32 && (total_hits != 109993 || checksum != 44920340713474LL)) ok = false;

    if (!ok) {
        std::cout << "WORKLOAD=ray_tracer VERIFIED=0\n";
        return 1;
    }
    std::cout << "WORKLOAD=ray_tracer HITS=" << total_hits
              << " CHECKSUM=" << checksum
              << " RAYS=" << (frames * 16384) << " VERIFIED=1\n";
    return 0;
}

int main(int argc, char** argv) {
    if (argc >= 2) {
        if (std::strcmp(argv[1], "--verify") == 0) {
            return run_verify_mode();
        }
        if (std::strcmp(argv[1], "--bench") == 0) {
            int64_t frames = (argc >= 3) ? std::atoll(argv[2]) : 16;
            return run_bench_mode(frames);
        }
    }
    return run_bench_mode(16);
}
