#import <Metal/Metal.h>
#import <simd/simd.h>

@interface FluxRenderer : NSObject
@property(nonatomic, readonly) id<MTLDevice> device;
+ (instancetype)shared;
- (id<MTLCommandBuffer>)encode:(id<MTLTexture>)texture
                        pitch:(float)pitch
                         time:(float)time
                         seed:(uint32_t)seed;
@end
