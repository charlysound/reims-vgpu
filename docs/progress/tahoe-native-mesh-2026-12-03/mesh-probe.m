// Bounded execution of the project's authored object/mesh fixtures in the guest.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <time.h>
#include <string.h>

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 3) { fprintf(stderr, "usage: mesh-probe library.metallib triangle|grid|writer\n"); return 2; }
        BOOL triangle = !strcmp(argv[2], "triangle"), grid = !strcmp(argv[2], "grid");
        BOOL writer = !strcmp(argv[2], "writer");
        if (!triangle && !grid && !writer) return 2;
        double started = now();
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device) { fprintf(stderr, "no Metal device\n"); return 3; }
        NSData *bytes = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
        if (!bytes) { fprintf(stderr, "cannot read owned fixture\n"); return 4; }
        void *copy = malloc(bytes.length);
        if (!copy) return 4;
        memcpy(copy, bytes.bytes, bytes.length);
        dispatch_data_t data = dispatch_data_create(copy, bytes.length, NULL, DISPATCH_DATA_DESTRUCTOR_FREE);
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithData:data error:&error];
        if (!library) { fprintf(stderr, "library: %s\n", error.description.UTF8String); return 5; }
        MTLMeshRenderPipelineDescriptor *d = [MTLMeshRenderPipelineDescriptor new];
        d.objectFunction = triangle ? [library newFunctionWithName:@"reflection_object"] :
            grid ? [library newFunctionWithName:@"mesh_barrier_object"] : nil;
        d.meshFunction = [library newFunctionWithName:triangle ? @"reflection_mesh" :
            grid ? @"mesh_barrier_grid" : @"mesh_barrier_writer"];
        d.fragmentFunction = [library newFunctionWithName:triangle ? @"reflection_mesh_fragment" : @"mesh_barrier_fragment"];
        MTLPixelFormat format = triangle ? MTLPixelFormatRGBA8Unorm : MTLPixelFormatRGBA32Uint;
        d.colorAttachments[0].pixelFormat = format;
        id<MTLRenderPipelineState> state = [device newRenderPipelineStateWithMeshDescriptor:d options:0 reflection:NULL error:&error];
        if (!state) { fprintf(stderr, "pipeline: %s\n", error.description.UTF8String); return 6; }
        NSUInteger side = triangle ? 64 : 8, stride = side * (triangle ? 4 : 16);
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:side height:side mipmapped:NO];
        td.storageMode = MTLStorageModeShared;
        td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        id<MTLTexture> target = [device newTextureWithDescriptor:td];
        if (!target) { fprintf(stderr, "texture refused\n"); return 7; }
        id<MTLBuffer> objectBuffer = nil, meshBuffer = nil;
        if (triangle) {
            float tint[] = {0, 1, 0, 1}, corners[] = {-.75f,-.75f,.75f,-.75f,0,.75f};
            objectBuffer = [device newBufferWithBytes:tint length:sizeof tint options:MTLResourceStorageModeShared];
            meshBuffer = [device newBufferWithBytes:corners length:sizeof corners options:MTLResourceStorageModeShared];
        } else if (grid) {
            uint32_t object[] = {0xdeadbeef,0xdeadbeef,0xdeadbeef,0xdeadbeef,2,1,7,9};
            uint32_t mesh[] = {0xdeadbeef,0xdeadbeef,0xdeadbeef,0xdeadbeef,8,8,42,99};
            objectBuffer = [device newBufferWithBytes:object length:sizeof object options:MTLResourceStorageModeShared];
            meshBuffer = [device newBufferWithBytes:mesh length:sizeof mesh options:MTLResourceStorageModeShared];
        } else {
            uint32_t zero[4] = {0};
            meshBuffer = [device newBufferWithBytes:zero length:sizeof zero options:MTLResourceStorageModeShared];
        }
        if (!meshBuffer || (!writer && !objectBuffer)) return 8;
        id<MTLCommandQueue> queue = [device newCommandQueue];
        NSUInteger mismatches = 0;
        // One task workgroup only; even a mistaken binding can emit at most the
        // fixture's bounded grid. Exercise both direct APIs in separate passes.
        for (NSUInteger threads = 0; threads != 3; ++threads) {
            MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
            pass.colorAttachments[0].texture = target;
            pass.colorAttachments[0].loadAction = MTLLoadActionClear;
            pass.colorAttachments[0].storeAction = MTLStoreActionStore;
            pass.colorAttachments[0].clearColor = MTLClearColorMake(writer ? 0 : 1, 0, 0, writer ? 0 : 1);
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            id<MTLBuffer> arguments = nil;
            if (threads == 2) {
                const uint32_t values[] = {0xfeed,1,1,1};
                id<MTLBuffer> upload = [device newBufferWithBytes:values length:sizeof values options:MTLResourceStorageModeShared];
                arguments = [device newBufferWithLength:sizeof values options:MTLResourceStorageModePrivate];
                id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
                [blit copyFromBuffer:upload sourceOffset:0 toBuffer:arguments destinationOffset:0 size:sizeof values];
                [blit endEncoding];
            }
            id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:pass];
            [e setRenderPipelineState:state];
            if (!writer) [e setObjectBuffer:objectBuffer offset:0 atIndex:0];
            [e setMeshBuffer:meshBuffer offset:0 atIndex:triangle ? 1 : 0];
            if (grid) { [e setObjectBufferOffset:16 atIndex:0]; [e setMeshBufferOffset:16 atIndex:0]; }
            MTLSize one = MTLSizeMake(1,1,1), meshSize = MTLSizeMake(triangle ? 3 : 1,1,1);
            if (threads == 2) [e drawMeshThreadgroupsWithIndirectBuffer:arguments indirectBufferOffset:4 threadsPerObjectThreadgroup:one threadsPerMeshThreadgroup:meshSize];
            else if (threads) [e drawMeshThreads:one threadsPerObjectThreadgroup:one threadsPerMeshThreadgroup:meshSize];
            else [e drawMeshThreadgroups:one threadsPerObjectThreadgroup:one threadsPerMeshThreadgroup:meshSize];
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            if (cb.status != MTLCommandBufferStatusCompleted) {
                fprintf(stderr, "command buffer: %s\n", cb.error.description.UTF8String); return 9;
            }
            NSMutableData *pixels = [NSMutableData dataWithLength:stride * side];
            [target getBytes:pixels.mutableBytes bytesPerRow:stride fromRegion:MTLRegionMake2D(0,0,side,side) mipmapLevel:0];
            if (triangle) {
                const uint8_t *p = pixels.bytes;
                const uint8_t green[] = {0,255,0,255}, red[] = {255,0,0,255};
                mismatches += memcmp(p+(32*side+32)*4,green,4) != 0;
                mismatches += memcmp(p,red,4) != 0;
            } else {
                const uint32_t *p = pixels.bytes;
                for (NSUInteger y=0;y<side;y++) for (NSUInteger x=0;x<side;x++) {
                    uint32_t expected[4] = {grid ? 1 : 0,0,0,grid ? 1 : 0};
                    if (grid && y==0 && x<2) { expected[0]=(uint32_t)x; expected[2]=42; expected[3]=99; }
                    if (writer && x==7 && y==7) expected[0]=0xAAAA;
                    mismatches += memcmp(p+(y*side+x)*4,expected,sizeof expected) != 0;
                }
                if (writer) { const uint32_t expected[]={3,2,1,7}; mismatches += memcmp(meshBuffer.contents,expected,sizeof expected)!=0; }
            }
        }
        NSDictionary *result = @{ @"mode": [NSString stringWithUTF8String:argv[2]],
            @"device": device.name, @"passes": @3, @"mismatches": @(mismatches),
            @"objectThreads": @(state.maxTotalThreadsPerObjectThreadgroup),
            @"meshThreads": @(state.maxTotalThreadsPerMeshThreadgroup),
            @"meshGrid": @(state.maxTotalThreadgroupsPerMeshGrid),
            @"seconds": @(now()-started) };
        NSData *json = [NSJSONSerialization dataWithJSONObject:result options:0 error:NULL];
        fwrite(json.bytes,1,json.length,stdout); putchar('\n');
        return mismatches ? 10 : 0;
    }
}
