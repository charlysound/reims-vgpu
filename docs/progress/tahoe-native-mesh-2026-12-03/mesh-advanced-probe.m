// Bounded native qualification of owned fixtures. No guest shader is harvested.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdint.h>
#include <string.h>

static id<MTLLibrary> load(id<MTLDevice> d, const char *path) {
    NSData *bytes = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path]];
    if (!bytes) return nil;
    void *copy = malloc(bytes.length); if (!copy) return nil;
    memcpy(copy,bytes.bytes,bytes.length);
    dispatch_data_t data=dispatch_data_create(copy,bytes.length,NULL,DISPATCH_DATA_DESTRUCTOR_FREE);
    NSError *error=nil;
    id<MTLLibrary> lib=[d newLibraryWithData:data error:&error];
    if (!lib) fprintf(stderr,"library: %s\n",error.description.UTF8String);
    return lib;
}
static id<MTLBuffer> shared(id<MTLDevice> d, NSUInteger bytes) {
    id<MTLBuffer> b=[d newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    if (b) memset(b.contents,0xff,bytes); return b;
}
static id<MTLBuffer> arguments(id<MTLDevice> d, id<MTLCommandBuffer> cb, MTLSize groups) {
    uint32_t words[]={0xfeed,(uint32_t)groups.width,(uint32_t)groups.height,(uint32_t)groups.depth};
    id<MTLBuffer> upload=[d newBufferWithBytes:words length:sizeof words options:MTLResourceStorageModeShared];
    id<MTLBuffer> gpu=[d newBufferWithLength:sizeof words options:MTLResourceStorageModePrivate];
    id<MTLBlitCommandEncoder> e=[cb blitCommandEncoder];
    [e copyFromBuffer:upload sourceOffset:0 toBuffer:gpu destinationOffset:0 size:sizeof words];
    [e endEncoding]; return gpu;
}
static BOOL completed(id<MTLCommandBuffer> cb) {
    [cb commit]; [cb waitUntilCompleted];
    if (cb.status==MTLCommandBufferStatusCompleted) return YES;
    fprintf(stderr,"command buffer: %s\n",cb.error.description.UTF8String); return NO;
}
static NSUInteger compare(const uint32_t *actual,const uint32_t *expected,NSUInteger words) {
    NSUInteger bad=0;
    for (NSUInteger i=0;i<words;i++) if(actual[i]!=expected[i]) {
        if(bad<4) fprintf(stderr,"word %lu: %08x != %08x\n",(unsigned long)i,actual[i],expected[i]);
        bad++;
    }
    return bad;
}
static void partial_expected(uint32_t *out,NSUInteger kind,MTLSize threads,MTLSize local) {
    for(NSUInteger i=0;i<128;i++) out[i]=0xdeadbeef;
    out[0]=(uint32_t)(threads.width*threads.height);
    for(NSUInteger by=0;by<threads.height;by+=local.height)
    for(NSUInteger bx=0;bx<threads.width;bx+=local.width) {
        uint32_t gx=(uint32_t)MIN(local.width,threads.width-bx);
        uint32_t gy=(uint32_t)MIN(local.height,threads.height-by),n=gx*gy,stay=MIN(n,3);
        uint32_t words[32],acc[32]={0},next[32];
        for(uint32_t i=0;i<n;i++) words[i]=3*i+1;
        for(NSUInteger round=0;round<2;round++) {
            for(uint32_t i=0;i<n;i++) next[i]=words[(i+1)%n];
            for(uint32_t i=0;i<n;i++) {acc[i]+=next[i];words[i]=next[i]+100;}
        }
        for(uint32_t y=0;y<gy;y++) for(uint32_t x=0;x<gx;x++) {
            uint32_t tid=x+gx*y;
            uint32_t value=kind==0 ? acc[tid]+words[(tid+2)%n] :
                kind==1 ? (tid<stay?((tid+1)%stay)*3+1:0xe0000000|tid) :
                (tid<stay?((tid+1)%stay)*5+2:0xe1000000|tid);
            NSUInteger at=4+2*(bx+x+threads.width*(by+y));
            out[at]=value;out[at+1]=gx|(gy<<8)|(tid<<16);
        }
    }
}

int main(int argc,const char **argv) {
 @autoreleasepool {
    if(argc!=3) return 2;
    NSString *mode=[NSString stringWithUTF8String:argv[2]];
    BOOL memory=[mode isEqual:@"memory"],partial=[mode isEqual:@"partial"];
    BOOL fold=[mode isEqual:@"fold"],quad=[mode isEqual:@"quad"],simd=[mode isEqual:@"simd"];
    BOOL grids=[mode isEqual:@"grids"];
    if(!memory&&!partial&&!fold&&!quad&&!simd&&!grids) return 2;
    id<MTLDevice> device=MTLCreateSystemDefaultDevice(); if(!device) return 3;
    id<MTLLibrary> lib=load(device,argv[1]); if(!lib) return 4;
    id<MTLCommandQueue> queue=[device newCommandQueue]; if(!queue) return 5;
    NSUInteger mismatches=0,passes=0;
    NSUInteger variants=partial?3:memory?2:fold?2:1;
    for(NSUInteger variant=0;variant<variants;variant++) {
        NSString *object=memory?@"mesh_object_memory_sums":fold?@"object_grid_counter":
            (quad||simd)?@"object_subgroups":grids?@"mesh_draws_object":
            @[@"mesh_partial_barrier_uniform",@"mesh_partial_barrier_early_return",@"mesh_partial_barrier_if"][variant];
        NSString *mesh=memory?@"mesh_memory_receiver":(quad||simd)?@"mesh_subgroups":
            grids?@"mesh_draws_mesh":@"mesh_partial_barrier_mesh";
        MTLMeshRenderPipelineDescriptor *d=[MTLMeshRenderPipelineDescriptor new];
        d.objectFunction=[lib newFunctionWithName:object]; d.meshFunction=[lib newFunctionWithName:mesh];
        if(!d.objectFunction||!d.meshFunction) return 6;
        d.rasterizationEnabled=grids;
        d.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA32Uint;
        if(grids) {
            d.fragmentFunction=[lib newFunctionWithName:@"mesh_draws_fragment"];
            d.colorAttachments[1].pixelFormat=MTLPixelFormatRGBA32Uint;
        }
        NSError *error=nil;
        id<MTLRenderPipelineState> state=[device newRenderPipelineStateWithMeshDescriptor:d options:0 reflection:NULL error:&error];
        if(!state) {fprintf(stderr,"pipeline: %s\n",error.description.UTF8String);return 7;}
        MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Uint width:8 height:8 mipmapped:NO];
        td.storageMode=MTLStorageModeShared;td.usage=MTLTextureUsageRenderTarget;
        id<MTLTexture> target=[device newTextureWithDescriptor:td];if(!target)return 8;
        id<MTLTexture> second=grids?[device newTextureWithDescriptor:td]:nil;
        NSUInteger commands=partial?2:quad?3:2;
        for(NSUInteger api=0;api<commands;api++) {
            MTLSize groups=MTLSizeMake(1,1,1),os=groups,ms=groups,threads=groups;
            if(memory){os.width=16;ms.width=8;}
            if(quad||simd){os.width=32;ms.width=32;threads.width=30;}
            if(fold) groups=variant?MTLSizeMake(33,17,5):MTLSizeMake(65536,1,1);
            if(partial){threads=api?MTLSizeMake(5,3,1):MTLSizeMake(6,1,1);os=api?MTLSizeMake(4,2,1):MTLSizeMake(4,1,1);}
            if(grids){groups.width=2;os.width=2;ms.width=3;}
            id<MTLBuffer> ob=shared(device,512),mb=shared(device,512);
            if(!ob||!mb)return 8;
            uint32_t expected[128];for(NSUInteger i=0;i<128;i++)expected[i]=UINT32_MAX;
            if(memory){uint32_t *p=ob.contents;for(NSUInteger i=0;i<16;i++)p[i]=(uint32_t)i*4+(variant?80:61);}
            if(fold)((uint32_t*)ob.contents)[0]=0;
            if(partial){for(NSUInteger i=0;i<128;i++)((uint32_t*)ob.contents)[i]=0xdeadbeef;((uint32_t*)ob.contents)[0]=0;}
            MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
            for(NSUInteger i=0;i<(grids?2:1);i++) {
                pass.colorAttachments[i].texture=i?second:target;
                pass.colorAttachments[i].loadAction=MTLLoadActionClear;
                pass.colorAttachments[i].storeAction=MTLStoreActionStore;
                pass.colorAttachments[i].clearColor=MTLClearColorMake(0,0,0,0);
            }
            id<MTLCommandBuffer> cb=[queue commandBuffer];
            id<MTLBuffer> args=(!partial&&api==1)?arguments(device,cb,groups):nil;
            id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:pass];[e setRenderPipelineState:state];
            [e setObjectBuffer:ob offset:0 atIndex:0];[e setMeshBuffer:mb offset:0 atIndex:0];
            if(memory){[e setObjectThreadgroupMemoryLength:variant?80:61 atIndex:0];[e setObjectThreadgroupMemoryLength:variant?272:241 atIndex:1];}
            if(partial){uint32_t ctl[]={2,3,0,0};[e setObjectBytes:ctl length:sizeof ctl atIndex:1];}
            if(grids){uint32_t ctl[]={1,1,0,0};[e setObjectBytes:ctl length:sizeof ctl atIndex:0];}
            if(partial||(quad&&api==2)) [e drawMeshThreads:threads threadsPerObjectThreadgroup:os threadsPerMeshThreadgroup:ms];
            else if(args)[e drawMeshThreadgroupsWithIndirectBuffer:args indirectBufferOffset:4 threadsPerObjectThreadgroup:os threadsPerMeshThreadgroup:ms];
            else[e drawMeshThreadgroups:groups threadsPerObjectThreadgroup:os threadsPerMeshThreadgroup:ms];
            [e endEncoding];if(!completed(cb))return 9;passes++;
            if(memory){const uint32_t *p=ob.contents;for(uint32_t i=0;i<8;i++){uint32_t a=(i+1)&15,b=(i+5)&15,c=(i+9)&15;expected[i]=(p[a]+a)+((p[b]*3)<<8)+((c+7)<<16)+((103+i)<<24);}mismatches+=compare(mb.contents,expected,8);}
            if(fold){expected[0]=(uint32_t)(groups.width*groups.height*groups.depth);mismatches+=compare(ob.contents,expected,1);}
            if(partial){partial_expected(expected,variant,threads,os);mismatches+=compare(ob.contents,expected,128);}
            if(quad||simd){
                for(NSUInteger stage=0;stage<2;stage++) {
                    uint32_t n=quad&&api==2&&stage==0?30:32;
                    for(uint32_t i=0;i<32;i++)expected[i]=i<n?(simd?496:(i&~3u)):UINT32_MAX;
                    mismatches+=compare(stage?mb.contents:ob.contents,expected,32);
                }
            }
            if(grids){
                for(NSUInteger which=0;which<2;which++) {
                    uint32_t pixels[256];[(which?second:target) getBytes:pixels bytesPerRow:128 fromRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0];
                    for(uint32_t y=0;y<8;y++)for(uint32_t x=0;x<8;x++) {
                        uint32_t word[4]={0};BOOL live=(y==0&&x==0)||(y==2&&x<2);uint32_t g=y==2?1:0;
                        if(live){if(which==0){word[0]=g;word[1]=2|(1<<16);word[2]=2|(1<<10)|(1<<20);word[3]=4|(1<<16);}
                            else{word[0]=x;word[2]=(1+g)|(1<<16);word[3]=3|(1<<10)|(1<<20);}}
                        mismatches+=compare(pixels+(y*8+x)*4,word,4);
                    }
                }
            }
        }
    }
    NSDictionary *result=@{@"mode":mode,@"device":device.name,@"passes":@(passes),@"mismatches":@(mismatches)};
    NSData *json=[NSJSONSerialization dataWithJSONObject:result options:0 error:NULL];fwrite(json.bytes,1,json.length,stdout);putchar('\n');
    return mismatches?10:0;
 }
}
