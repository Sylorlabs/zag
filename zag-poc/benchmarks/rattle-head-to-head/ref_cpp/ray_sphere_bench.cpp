// ref_cpp/ray_sphere_bench.cpp — C++ reference counterpart to workloads/ray_sphere_bench.zag.
// Build: g++ -O3 -march=native -ffp-contract=off -std=c++20 ray_sphere_bench.cpp -o ray_sphere_bench

#include <cmath>
#include <cstdint>
#include <cstring>
#include <iostream>
#include <vector>

struct Scene {
    int32_t ns;
    int32_t nclusters;
    double* cx;
    double* cy;
    double* cz;
    double* rad;
    double* cr;
    double* cg;
    double* cb;
    double* bminx;
    double* bminy;
    double* bminz;
    double* bmaxx;
    double* bmaxy;
    double* bmaxz;
};

static int32_t parse_pos_i32(const char* s, int64_t limit) {
    size_t n = std::strlen(s);
    if (n == 0 || n > 10) return -1;
    int64_t v = 0;
    for (size_t i = 0; i < n; ++i) {
        int64_t d = static_cast<int64_t>(static_cast<unsigned char>(s[i])) - 48;
        if (d < 0 || d > 9) return -1;
        v = v * 10 + d;
    }
    if (v > limit) return -1;
    return static_cast<int32_t>(v);
}

static inline int64_t clamp_u8_f64(double x) {
    if (x <= 0.0) return 0;
    if (x >= 1.0) return 255;
    int64_t v = static_cast<int64_t>(x * 255.0);
    if (v < 0) return 0;
    if (v > 255) return 255;
    return v;
}

static void build_scene(Scene* sc, int64_t seed) {
    int32_t ns = sc->ns;
    int32_t nclusters = sc->nclusters;
    double* cx = sc->cx;
    double* cy = sc->cy;
    double* cz = sc->cz;
    double* rad = sc->rad;
    double* cr = sc->cr;
    double* cg = sc->cg;
    double* cb = sc->cb;
    double* bminx = sc->bminx;
    double* bminy = sc->bminy;
    double* bminz = sc->bminz;
    double* bmaxx = sc->bmaxx;
    double* bmaxy = sc->bmaxy;
    double* bmaxz = sc->bmaxz;

    int64_t st = (seed * 1103515245LL + 12345LL) & 2147483647LL;
    for (int32_t i = 0; i < ns; ++i) {
        st = (st * 1103515245LL + 12345LL) & 2147483647LL;
        double rx = static_cast<double>(st & 1023) / 1024.0;
        st = (st * 1103515245LL + 12345LL) & 2147483647LL;
        double ry = static_cast<double>(st & 1023) / 1024.0;
        st = (st * 1103515245LL + 12345LL) & 2147483647LL;
        double rz = static_cast<double>(st & 1023) / 1024.0;
        st = (st * 1103515245LL + 12345LL) & 2147483647LL;
        double rr = static_cast<double>(st & 255) / 256.0;

        int32_t cluster = i / 8;
        double base_x = (static_cast<double>(cluster % 4) - 1.5) * 2.25;
        double base_y = (static_cast<double>((cluster / 4) % 4) - 1.5) * 1.75;
        double base_z = 0.0 - 4.0 - (static_cast<double>(cluster / 16) * 2.5);

        cx[i] = base_x + (rx - 0.5) * 1.5;
        cy[i] = base_y + (ry - 0.5) * 1.5;
        cz[i] = base_z - rz * 1.5;
        rad[i] = 0.25 + rr * 0.375;

        cr[i] = 0.25 + rx * 0.75;
        cg[i] = 0.25 + ry * 0.75;
        cb[i] = 0.25 + rz * 0.75;
    }

    for (int32_t c = 0; c < nclusters; ++c) {
        int32_t first = c * 8;
        int32_t last = first + 8;
        if (last > ns) last = ns;
        double mnx = cx[first] - rad[first];
        double mny = cy[first] - rad[first];
        double mnz = cz[first] - rad[first];
        double mxx = cx[first] + rad[first];
        double mxy = cy[first] + rad[first];
        double mxz = cz[first] + rad[first];
        for (int32_t j = first + 1; j < last; ++j) {
            double x0 = cx[j] - rad[j];
            double y0 = cy[j] - rad[j];
            double z0 = cz[j] - rad[j];
            double x1 = cx[j] + rad[j];
            double y1 = cy[j] + rad[j];
            double z1 = cz[j] + rad[j];
            if (x0 < mnx) mnx = x0;
            if (y0 < mny) mny = y0;
            if (z0 < mnz) mnz = z0;
            if (x1 > mxx) mxx = x1;
            if (y1 > mxy) mxy = y1;
            if (z1 > mxz) mxz = z1;
        }
        bminx[c] = mnx;
        bminy[c] = mny;
        bminz[c] = mnz;
        bmaxx[c] = mxx;
        bmaxy[c] = mxy;
        bmaxz[c] = mxz;
    }
}

static int64_t render_pass(const Scene* sc, int32_t width, int32_t height, int64_t* hits_out) {
    int32_t ns = sc->ns;
    int32_t nclusters = sc->nclusters;
    const double* cx = sc->cx;
    const double* cy = sc->cy;
    const double* cz = sc->cz;
    const double* rad = sc->rad;
    const double* cr = sc->cr;
    const double* cg = sc->cg;
    const double* cb = sc->cb;
    const double* bminx = sc->bminx;
    const double* bminy = sc->bminy;
    const double* bminz = sc->bminz;
    const double* bmaxx = sc->bmaxx;
    const double* bmaxy = sc->bmaxy;
    const double* bmaxz = sc->bmaxz;

    const double ox = 0.0, oy = 0.0, oz = 2.0;
    const double lx = 0.5, ly = 0.75, lz = 0.4330127018922193;

    double inv_w = 1.0 / static_cast<double>(width);
    double inv_h = 1.0 / static_cast<double>(height);
    double aspect = static_cast<double>(width) * inv_h;

    int64_t hash = 2166136261LL;
    int64_t hits = 0;

    for (int32_t py = 0; py < height; ++py) {
        double v = 1.0 - 2.0 * ((static_cast<double>(py) + 0.5) * inv_h);
        for (int32_t px = 0; px < width; ++px) {
            double u = (2.0 * ((static_cast<double>(px) + 0.5) * inv_w) - 1.0) * aspect;
            double raw_dx = u;
            double raw_dy = v;
            double raw_dz = -1.5;
            double inv_len = 1.0 / std::sqrt(raw_dx * raw_dx + raw_dy * raw_dy + raw_dz * raw_dz);
            double dx = raw_dx * inv_len;
            double dy = raw_dy * inv_len;
            double dz = raw_dz * inv_len;

            double invx = 1000000000000.0;
            if (dx > 0.000000000001 || dx < -0.000000000001) invx = 1.0 / dx;
            double invy = 1000000000000.0;
            if (dy > 0.000000000001 || dy < -0.000000000001) invy = 1.0 / dy;
            double invz = 1000000000000.0;
            if (dz > 0.000000000001 || dz < -0.000000000001) invz = 1.0 / dz;

            double best_t = 1000000.0;
            int32_t best_idx = -1;

            for (int32_t c = 0; c < nclusters; ++c) {
                double tx1 = (bminx[c] - ox) * invx;
                double tx2 = (bmaxx[c] - ox) * invx;
                double tmin = tx1, tmax = tx2;
                if (tx2 < tx1) { tmin = tx2; tmax = tx1; }

                double ty1 = (bminy[c] - oy) * invy;
                double ty2 = (bmaxy[c] - oy) * invy;
                double tymin = ty1, tymax = ty2;
                if (ty2 < ty1) { tymin = ty2; tymax = ty1; }
                if (tymin > tmin) tmin = tymin;
                if (tymax < tmax) tmax = tymax;

                double tz1 = (bminz[c] - oz) * invz;
                double tz2 = (bmaxz[c] - oz) * invz;
                double tzmin = tz1, tzmax = tz2;
                if (tz2 < tz1) { tzmin = tz2; tzmax = tz1; }
                if (tzmin > tmin) tmin = tzmin;
                if (tzmax < tmax) tmax = tzmax;

                if (tmax >= 0.001 && tmin <= tmax && tmin <= best_t) {
                    int32_t s = c * 8;
                    int32_t s_end = s + 8;
                    if (s_end > ns) s_end = ns;
                    for (; s < s_end; ++s) {
                        double ocx = ox - cx[s];
                        double ocy = oy - cy[s];
                        double ocz = oz - cz[s];
                        double b = ocx * dx + ocy * dy + ocz * dz;
                        double r = rad[s];
                        double cc = ocx * ocx + ocy * ocy + ocz * ocz - r * r;
                        double disc = b * b - cc;
                        if (disc > 0.0) {
                            double t = (-b) - std::sqrt(disc);
                            if (t > 0.001 && t < best_t) {
                                best_t = t;
                                best_idx = s;
                            }
                        }
                    }
                }
            }

            int64_t pr = 0, pg = 0, pb = 0;
            if (best_idx >= 0) {
                ++hits;
                double hx = ox + dx * best_t;
                double hy = oy + dy * best_t;
                double hz = oz + dz * best_t;
                double inv_r = 1.0 / rad[best_idx];
                double nx = (hx - cx[best_idx]) * inv_r;
                double ny = (hy - cy[best_idx]) * inv_r;
                double nz = (hz - cz[best_idx]) * inv_r;
                double ndotl = nx * lx + ny * ly + nz * lz;
                if (ndotl < 0.0) ndotl = 0.0;
                double shade = 0.125 + 0.875 * ndotl;
                pr = clamp_u8_f64(cr[best_idx] * shade);
                pg = clamp_u8_f64(cg[best_idx] * shade);
                pb = clamp_u8_f64(cb[best_idx] * shade);
            } else {
                double sky = 0.5 * (dy + 1.0);
                pr = clamp_u8_f64(0.5 + 0.25 * (1.0 - sky));
                pg = clamp_u8_f64(0.625 + 0.25 * (1.0 - sky));
                pb = clamp_u8_f64(0.875 + 0.125 * sky);
            }

            int64_t rgb = (pr << 16) | (pg << 8) | pb;
            hash = ((hash ^ rgb) * 16777619LL) & 4294967295LL;
        }
    }

    *hits_out = hits;
    return hash;
}

int main(int argc, char** argv) {
    if (argc < 4 || argc > 5) {
        std::cerr << "usage: ray_sphere_bench WIDTH HEIGHT NUM_SPHERES [SEED]\n";
        return 2;
    }
    int32_t width = parse_pos_i32(argv[1], 4096);
    int32_t height = parse_pos_i32(argv[2], 4096);
    int32_t ns = parse_pos_i32(argv[3], 16384);
    int32_t seed = 1337;
    if (argc == 5) seed = parse_pos_i32(argv[4], 2147483647);
    if (width <= 0 || height <= 0 || ns <= 0 || seed < 0) {
        std::cerr << "invalid arguments\n";
        return 2;
    }

    int32_t nclusters = (ns + 7) / 8;
    std::vector<double> cx(ns), cy(ns), cz(ns), rad(ns), cr(ns), cg(ns), cb(ns);
    std::vector<double> bminx(nclusters), bminy(nclusters), bminz(nclusters);
    std::vector<double> bmaxx(nclusters), bmaxy(nclusters), bmaxz(nclusters);

    Scene sc{ns, nclusters, cx.data(), cy.data(), cz.data(), rad.data(), cr.data(), cg.data(), cb.data(),
             bminx.data(), bminy.data(), bminz.data(), bmaxx.data(), bmaxy.data(), bmaxz.data()};

    build_scene(&sc, static_cast<int64_t>(seed));

    int64_t hits = 0;
    int64_t hash = render_pass(&sc, width, height, &hits);

    std::cout << "ok width=" << width
              << " height=" << height
              << " spheres=" << ns
              << " hits=" << hits
              << " checksum=" << hash << "\n";
    return 0;
}
