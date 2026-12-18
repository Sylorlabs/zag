// Single-queue Vulkan test double for the bounded fill witness. No GPU work
// occurs here. Only the calls used by the adapter are implemented.
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
typedef uint64_t H;
typedef uint32_t U;
typedef struct { H size; unsigned char *data; } Buffer;
static Buffer *bound;
static int32_t value, count;
static int mode(void) {
    const char *s = getenv("ZAG_FAKE_VK_MODE");
    return s ? atoi(s) : (value <= -101 && value >= -104 ? -value-100 : 0);
}
int vkCreateShaderModule(H d, H info, H alloc, H *out) { *out=101; return 0; }
void vkDestroyShaderModule(H d, H h, H a) { if(h!=101) abort(); }
int vkCreateBuffer(H d, H info, H alloc, H *out) {
    H *w=(H *)(uintptr_t)info;
    Buffer *b=calloc(1,sizeof(*b)); if(!b) return -1;
    b->size=w[3]; *out=(H)(uintptr_t)b; return 0;
}
void vkDestroyBuffer(H d, H h, H a) {
    Buffer *b=(Buffer *)(uintptr_t)h;
    if(bound==b) bound=NULL;
    free(b);
}
void vkGetBufferMemoryRequirements(H d,H h,H req) {
    Buffer *b=(Buffer *)(uintptr_t)h; H *r=(H *)(uintptr_t)req;
    r[0]=b->size; r[1]=4; r[2]=1;
}
void vkGetPhysicalDeviceMemoryProperties(H p,H props) {
    U *u=(U *)(uintptr_t)props; u[0]=1; u[1]=6;
}
int vkAllocateMemory(H d,H info,H alloc,H *out) {
    H *w=(H *)(uintptr_t)info;
    void *p=calloc(1,(size_t)w[2]); if(!p) return -1;
    *out=(H)(uintptr_t)p; return 0;
}
void vkFreeMemory(H d,H h,H a) { free((void *)(uintptr_t)h); }
int vkBindBufferMemory(H d,H h,H mem,H offset) {
    bound=(Buffer *)(uintptr_t)h; bound->data=(unsigned char *)(uintptr_t)mem; return 0;
}
int vkMapMemory(H d,H mem,H offset,H size,H flags,H *out) { *out=mem+offset; return 0; }
void vkUnmapMemory(H d,H mem) {}
int vkCreateDescriptorSetLayout(H d,H i,H a,H *o) { *o=102; return 0; }
void vkDestroyDescriptorSetLayout(H d,H h,H a) { if(h!=102) abort(); }
int vkCreatePipelineLayout(H d,H i,H a,H *o) { *o=103; return 0; }
void vkDestroyPipelineLayout(H d,H h,H a) { if(h!=103) abort(); }
int vkCreateComputePipelines(H d,H c,H n,H i,H a,H *o) { *o=104; return 0; }
void vkDestroyPipeline(H d,H h,H a) { if(h!=104) abort(); }
int vkCreateDescriptorPool(H d,H i,H a,H *o) { *o=105; return 0; }
void vkDestroyDescriptorPool(H d,H h,H a) { if(h!=105) abort(); }
int vkAllocateDescriptorSets(H d,H i,H *o) { *o=106; return 0; }
void vkUpdateDescriptorSets(H d,H n,H w,H c,H i) {
    H *write=(H *)(uintptr_t)w;
    H *bufinfo=(H *)(uintptr_t)write[6];
    if((Buffer *)(uintptr_t)bufinfo[0]!=bound) abort();
}
int vkAllocateCommandBuffers(H d,H i,H *o) { *o=107; return 0; }
void vkFreeCommandBuffers(H d,H p,U n,H o) { if(*(H *)(uintptr_t)o!=107) abort(); }
int vkBeginCommandBuffer(H c,H i) { return 0; }
static int barrier_seen;
void vkCmdPipelineBarrier(H c,U src,U dst,U flags,U n,H barriers,U bn,H buffers,U in,H images) {
    H *b=(H *)(uintptr_t)barriers;
    if(src!=2048 || dst!=16384 || flags || n!=1 || bn || buffers || in || images
       || b[0]!=46 || b[1]!=0 || b[2]!=((H)8192<<32 | 64)) abort();
    barrier_seen=1;
}
int vkEndCommandBuffer(H c) { if(!barrier_seen) abort(); barrier_seen=0; return 0; }
void vkCmdBindPipeline(H c,U p,H h) { if(h!=104) abort(); }
void vkCmdBindDescriptorSets(H c,U p,H l,U f,U n,H sets,U dn,H ds) {}
void vkCmdPushConstants(H c,H l,U s,U o,U n,H data) {
    const int32_t *v=(const int32_t *)(uintptr_t)data;
    if(n!=8) abort(); value=v[0]; count=v[1];
}
void vkCmdDispatch(H c,U x,U y,U z) {
    if(!bound || count<0 || (H)(count+1)*4>bound->size || x!=(U)count) abort();
    int32_t *p=(int32_t *)bound->data;
    for(int32_t i=0;i<count;i++) p[i]=value;
    if(mode()==2 && count>0) p[0]=value+1;
    if(mode()==3) p[count]=0;
}
int vkCreateFence(H d,H i,H a,H *o) { *o=108; return 0; }
void vkDestroyFence(H d,H h,H a) { if(h!=108) abort(); }
int vkQueueSubmit(H q,H n,H i,H f) { return mode()==1 ? -1 : 0; }
int vkWaitForFences(H d,H n,H f,H all,H timeout) { return mode()==4 ? 2 : 0; }
