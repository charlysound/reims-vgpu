// Declarations for newer Metal selectors when building the bundle with SDK 26.
// Their callers still check respondsToSelector: on guests that lack them.
#pragma once

#import <Metal/Metal.h>

#if __MAC_OS_X_VERSION_MAX_ALLOWED < 270000
// Both public enums have a signed Int raw value. No enum constants are
// needed here: unsupported tensor commands are refused, and the pipeline
// wrapper preserves the descriptor's integer value.
typedef NSInteger MTLForwardProgressUsage;
typedef NSInteger MTLTensorPlaneType;
@class MTLTensorBufferAttachments;

@interface MTLComputePipelineDescriptor (RgfxSDK26Declarations)
@property(nonatomic) MTLForwardProgressUsage forwardProgressUsage;
@end

@interface MTLTextureViewDescriptor (RgfxSDK26Declarations)
@property(nonatomic) float minLOD;
@end
#endif
