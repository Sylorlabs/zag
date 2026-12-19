// ref_cpp/stencil_2d_bench.cpp — C++ reference counterpart to workloads/stencil_2d_bench.zag.
// Build: g++ -O3 -march=native -ffp-contract=off -std=c++20 stencil_2d_bench.cpp -o stencil_2d_bench

#include <cstdint>
#include <cstring>
#include <iostream>
#include <vector>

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

static void init_grid(double* g, int32_t nx, int32_t ny) {
    for (int32_t y = 0; y < ny; ++y) {
        int32_t row = y * nx;
        for (int32_t x = 0; x < nx; ++x) {
            double v = 0.0;
            if (y == 0) v = 100.0;
            else if (y == ny - 1) v = 25.0;
            else if (x == 0) v = 50.0;
            else if (x == nx - 1) v = 10.0;
            g[row + x] = v;
        }
    }
}

static void jacobi_step(const double* __restrict src, double* __restrict dst, int32_t nx, int32_t ny) {
    int32_t ymax = ny - 1;
    int32_t xmax = nx - 1;
    for (int32_t y = 1; y < ymax; ++y) {
        int32_t row = y * nx;
        int32_t up = row - nx;
        int32_t dn = row + nx;
        for (int32_t x = 1; x < xmax; ++x) {
            double c = src[row + x];
            double nbr = src[row + x - 1] + src[row + x + 1] + src[up + x] + src[dn + x];
            dst[row + x] = 0.5 * c + 0.125 * nbr;
        }
    }
}

static int64_t grid_checksum(const double* g, int32_t nx, int32_t ny) {
    int64_t h = 2166136261LL;
    int32_t ymax = ny - 1;
    int32_t xmax = nx - 1;
    for (int32_t y = 1; y < ymax; ++y) {
        int32_t row = y * nx;
        for (int32_t x = 1; x < xmax; ++x) {
            int64_t q = static_cast<int64_t>(g[row + x] * 1000000.0);
            h = ((h ^ q) * 16777619LL) & 4294967295LL;
        }
    }
    return h;
}

int main(int argc, char** argv) {
    if (argc != 4) {
        std::cerr << "usage: stencil_2d_bench NX NY STEPS\n";
        return 2;
    }
    int32_t nx = parse_pos_i32(argv[1], 4096);
    int32_t ny = parse_pos_i32(argv[2], 4096);
    int32_t steps = parse_pos_i32(argv[3], 100000);
    if (nx < 3 || ny < 3 || steps <= 0) {
        std::cerr << "invalid arguments (require NX>=3, NY>=3, STEPS>=1)\n";
        return 2;
    }

    int32_t total = nx * ny;
    std::vector<double> a(static_cast<size_t>(total));
    std::vector<double> b(static_cast<size_t>(total));
    init_grid(a.data(), nx, ny);
    init_grid(b.data(), nx, ny);

    for (int32_t s = 0; s < steps; ++s) {
        if ((s & 1) == 0) jacobi_step(a.data(), b.data(), nx, ny);
        else jacobi_step(b.data(), a.data(), nx, ny);
    }

    const double* final_grid = ((steps & 1) == 1) ? b.data() : a.data();
    int32_t center_idx = (ny / 2) * nx + (nx / 2);
    int64_t center_u6 = static_cast<int64_t>(final_grid[center_idx] * 1000000.0);
    int64_t csum = grid_checksum(final_grid, nx, ny);

    std::cout << "ok nx=" << nx
              << " ny=" << ny
              << " steps=" << steps
              << " center_u6=" << center_u6
              << " checksum=" << csum << "\n";
    return 0;
}
