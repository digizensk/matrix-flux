#import "FluxRenderer.h"
#import <CoreText/CoreText.h>

typedef struct {
    vector_float2 size;
    float pitch, seconds;
    uint32_t seed, count;
} FluxFrame;

// Rasterize system fonts once. Each glyph fits inside a padded 64-pixel square.
static id<MTLTexture> makeAtlas(id<MTLCommandQueue> queue, uint32_t *count) {
    id<MTLDevice> device = queue.device;
    NSString *alphabet = @"アイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモ"
                          "ヤユヨラリルレロワヲンアカサタナツテヒミヌスモリシネセマニエ"
                          "アイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワヲン0123456789ABCEFGHJKMNPQRSUVWXYZπΔΩΣΛΘΦΨΞΓЖИПДЦЧШЯЮЗБФ";
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(NULL, 1024, 1024, 8, 1024, gray, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (!ctx) return nil;
    CGContextSetGrayFillColor(ctx, 1, 1);
    CGContextSetShouldSmoothFonts(ctx, false);
    CTFontRef kana = CTFontCreateWithName(CFSTR("HiraginoSans-W6"), 56, NULL);
    CTFontRef latin = CTFontCreateWithName(CFSTR("Menlo-Regular"), 56, NULL);
    uint32_t slot = 0;
    for (NSUInteger i = 0; i < alphabet.length && slot < 256; i++) {
        UniChar c = [alphabet characterAtIndex:i];
        CTFontRef font = c >= 0x3000 ? kana : latin;
        CGGlyph glyph;
        if (!CTFontGetGlyphsForCharacters(font, &c, &glyph, 1)) continue;
        CGRect box = CTFontGetBoundingRectsForGlyphs(font, kCTFontOrientationHorizontal,
                                                     &glyph, NULL, 1);
        if (CGRectIsEmpty(box)) continue;
        CGFloat scale = 52.0 / MAX(box.size.width, box.size.height);
        CGFloat stretch = MIN(1.22, 52.0 / (box.size.width * scale));
        CGPoint origin = CGPointMake(-CGRectGetMidX(box), -CGRectGetMidY(box));
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, 32 + 64 * (slot % 16), 992 - 64 * (slot / 16));
        CGContextScaleCTM(ctx, scale * stretch, scale);
        CTFontDrawGlyphs(font, &glyph, &origin, 1, ctx);
        CGContextRestoreGState(ctx);
        slot++;
    }
    CFRelease(kana);
    CFRelease(latin);
    *count = slot;
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm
                                                                                  width:1024 height:1024 mipmapped:YES];
    desc.storageMode = MTLStorageModeShared;
    desc.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> atlas = [device newTextureWithDescriptor:desc];
    [atlas replaceRegion:MTLRegionMake2D(0, 0, 1024, 1024) mipmapLevel:0
               withBytes:CGBitmapContextGetData(ctx) bytesPerRow:1024];
    CGContextRelease(ctx);
    if (!slot || !atlas) return nil;
    // Pre-filter small glyphs for preview windows and non-Retina screens.
    id<MTLCommandBuffer> setup = [queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [setup blitCommandEncoder];
    [blit generateMipmapsForTexture:atlas];
    [blit endEncoding];
    [setup commit];
    return atlas;
}

@implementation FluxRenderer {
    id<MTLCommandQueue> _queue;
    id<MTLRenderPipelineState> _pipeline;
    id<MTLTexture> _atlas;
    uint32_t _count;
}

+ (instancetype)shared {
    static FluxRenderer *renderer;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ renderer = [[self alloc] init]; });
    return renderer;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _device = MTLCreateSystemDefaultDevice();
    _queue = [_device newCommandQueue];
    if (!_queue) return nil;
    NSError *error = nil;
    NSBundle *bundle = [NSBundle bundleForClass:self.class];
    NSURL *url = [bundle URLForResource:@"Rain" withExtension:@"metal"];
    NSString *shader = url ? [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&error] : nil;
    id<MTLLibrary> lib = shader ? [_device newLibraryWithSource:shader options:nil error:&error] : nil;
    if (!lib) { NSLog(@"Matrix Flux shader: %@", error); return nil; }
    MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
    desc.vertexFunction = [lib newFunctionWithName:@"rainVertex"];
    desc.fragmentFunction = [lib newFunctionWithName:@"rainFragment"];
    desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    _pipeline = [_device newRenderPipelineStateWithDescriptor:desc error:&error];
    if (!_pipeline) { NSLog(@"Matrix Flux pipeline: %@", error); return nil; }
    _atlas = makeAtlas(_queue, &_count);
    return _atlas ? self : nil;
}

- (id<MTLCommandBuffer>)encode:(id<MTLTexture>)texture pitch:(float)pitch
                         time:(float)time seed:(uint32_t)seed {
    if (!texture || pitch < 1) return nil;
    FluxFrame frame = {{texture.width, texture.height}, pitch, time, seed, _count};
    NSUInteger cells = (NSUInteger)ceilf(frame.size.x / pitch) * (NSUInteger)ceilf(frame.size.y / pitch);
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = texture;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> commands = [_queue commandBuffer];
    id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
    if (!encoder) return nil;
    [encoder setRenderPipelineState:_pipeline];
    [encoder setVertexBytes:&frame length:sizeof(frame) atIndex:0];
    [encoder setFragmentTexture:_atlas atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:cells];
    [encoder endEncoding];
    return commands;
}
@end
