// Minimal Vulkan discovery witness. Unexpected calls to generated stubs abort.
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
typedef uint32_t U;
typedef int64_t H;
typedef struct {
    U initial[11];
    uint64_t alignment, address;
    U intermediate[39], groups[3];
    unsigned char rest[384];
} Limits;
typedef struct {
    U api, driver, vendor, device, type;
    char name[256];
    unsigned char uuid[16];
    Limits limits;
    unsigned char rest[40];
} Props;
_Static_assert(__builtin_offsetof(Props, limits) == 296, "limits offset");
_Static_assert(__builtin_offsetof(Props, limits.groups) == 516, "groups offset");
typedef struct { U flags, count, timestamp, x, y, z; } Queue;
int vkCreateInstance(H info, H alloc, H *out) { *out = 10; return 0; }
void vkDestroyInstance(H instance, H alloc) { if (instance != 10) abort(); }
int vkEnumeratePhysicalDevices(H instance, U *count, H *out) {
    if (!out) { *count = 3; return 0; }
    if (*count < 3) abort();
    out[0] = 11; out[1] = 22; out[2] = 33; *count = 3; return 0;
}
void vkGetPhysicalDeviceProperties(H p, Props *out) {
    memset(out, 0, sizeof(*out));
    out->driver = 98765; out->vendor = 4660; out->device = (U)p;
    out->type = p == 11 ? 4 : p == 22 ? 1 : 2;
    out->limits.initial[7] = 268435456;
    out->limits.groups[0] = p == 33 ? 17 : 70000;
#ifdef FULL_DISPATCH
    out->limits.groups[0] = 70000;
#endif
    out->limits.groups[1] = 80000; out->limits.groups[2] = 90000;
#ifdef NO_DISCRETE_QUEUE
    if (p == 33) out->limits.groups[0] = 0;
#endif
#ifdef ONLY_CPU
    if (p != 11) out->limits.groups[0] = 0;
#endif
}
void vkGetPhysicalDeviceQueueFamilyProperties(H p, U *count, Queue *out) {
    if (!out) { *count = 2; return; }
    out[0] = (Queue){1,1}; out[1] = (Queue){2,1}; *count = 2;
}
int vkCreateDevice(H p, H info, H alloc, H *out) {
#ifdef FAIL_DISCRETE_DEVICE
    if (p == 33) return -1;
#endif
    *out = p + 100; return 0;
}
void vkGetDeviceQueue(H device, U family, U index, H *out) {
    if (family != 1 || index != 0) abort();
    *out = device + 100;
}
int vkCreateCommandPool(H device, H info, H alloc, H *out) { *out = device + 200; return 0; }
void vkDestroyCommandPool(H device, H pool, H alloc) { if (pool != device + 200) abort(); }
void vkDestroyDevice(H device, H alloc) { if (device < 100) abort(); }
int vkDeviceWaitIdle(H device) { return 0; }
