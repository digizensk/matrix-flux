#import <ScreenSaver/ScreenSaver.h>
#import <QuartzCore/QuartzCore.h>
#import "FluxRenderer.h"
#import <time.h>
#import "FluxTiming.h"

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "Failed at line %d: %s\n", __LINE__, #x); exit(1); } } while (0)

static id<MTLTexture> target(FluxRenderer *renderer, NSUInteger w, NSUInteger h) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget;
    d.storageMode = MTLStorageModeShared;
    return [renderer.device newTextureWithDescriptor:d];
}

static void render(FluxRenderer *renderer, NSUInteger w, NSUInteger h, float pitch, NSString *name) {
    id<MTLTexture> texture = target(renderer, w, h);
    CHECK(texture);
    const float times[] = {0, 0.1, 299.97, 300, 301, 600, 3600, 28800};
    NSMutableData *data = [NSMutableData dataWithLength:w*h*4];
    UInt8 *bytes = data.mutableBytes;
    for (unsigned i = 0; i < sizeof(times)/sizeof(float); i++) {
        id<MTLCommandBuffer> cb = [renderer encode:texture pitch:pitch time:times[i] seed:5678];
        [cb commit];
        [cb waitUntilCompleted];
        CHECK(cb.status == MTLCommandBufferStatusCompleted);
        [texture getBytes:bytes bytesPerRow:w*4 fromRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0];
        NSUInteger bands[10] = {0}, bright = 0;
        for (NSUInteger y=0; y<h; y+=2) for (NSUInteger x=0; x<w; x+=2) {
            UInt8 *p = bytes + 4*(y*w+x);
            if (p[1] > 45 && p[1] > p[0]) bands[x*10/w]++;
            if (p[2] > 140) bright++;
        }
        for (int j=0; j<10; j++) CHECK(bands[j] > 0);
        CHECK(bright > 0);
        if (!i && name) {
            NSBitmapImageRep *img = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO isPlanar:NO
                colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:3*w bitsPerPixel:24];
            UInt8 *out = img.bitmapData;
            for (NSUInteger n=0; n<w*h; n++) for (int c=0; c<3; c++) out[3*n+c] = bytes[4*n+2-c];
            CHECK([[img representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:name atomically:YES]);
        }
    }
    printf("Coverage passed for %lux%lu\n", w, h);
}

static void testWindow(Class cls, NSScreen *screen, BOOL preview) {
    NSRect rect = screen.frame;
    if (preview) rect.size = NSMakeSize(320,200);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:rect styleMask:0 backing:NSBackingStoreBuffered defer:NO];
    ScreenSaverView *saver = [[cls alloc] initWithFrame:NSMakeRect(0,0,1470,956) isPreview:preview];
    CHECK(saver);
    [window.contentView addSubview:saver];
    if (preview) saver.frame = window.contentView.bounds;
    [window display];
    CAMetalLayer *surface = nil;
    for (CALayer *l in saver.layer.sublayers) if ([l isKindOfClass:CAMetalLayer.class]) surface = (id)l;
    CHECK(surface);
    for (int i=0; i<3; i++) {
        [saver startAnimation];
        CHECK(saver.isAnimating);
        CADisplayLink *link = [saver valueForKey:@"link"];
        CHECK(preview ? link == nil : link != nil);
        if (link) {
            float rate = link.preferredFrameRateRange.preferred;
            CHECK(rate > 0 && rate <= 120);
        }
        [saver animateOneFrame];
        [CATransaction flush];
        CHECK(NSEqualSizes(surface.drawableSize, [window convertRectToBacking:window.contentView.bounds].size));
        [saver stopAnimation];
        CHECK(!saver.isAnimating);
        CHECK([saver valueForKey:@"link"] == nil);
    }
    printf("Start/stop passed at %.0fx%.0f\n", surface.drawableSize.width, surface.drawableSize.height);
}

static void benchmark(FluxRenderer *renderer) {
    id<MTLTexture> texture = target(renderer, 5160, 2160);
    clock_t start = clock();
    double gpu = 0;
    for (int i=0; i<180; i++) @autoreleasepool {
        id<MTLCommandBuffer> cb = [renderer encode:texture pitch:32 time:i/30.f seed:42];
        [cb commit];
        [cb waitUntilCompleted];
        CHECK(cb.status == MTLCommandBufferStatusCompleted);
        gpu += cb.GPUEndTime - cb.GPUStartTime;
    }
    printf("Offscreen 5160x2160: %.3f CPU ms/frame, %.3f GPU ms/frame\n",
           (clock()-start)*1000.0/CLOCKS_PER_SEC/180, gpu*1000/180);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc == 2);
        CHECK(FluxTargetFPS(100, NO) == 100);
        CHECK(FluxTargetFPS(60, NO) == 60);
        CHECK(FluxTargetFPS(120, NO) == 120);
        CHECK(FluxTargetFPS(144, NO) == 72);
        CHECK(FluxTargetFPS(100, YES) == 25);
        CHECK(FluxTargetFPS(60, YES) == 30);
        CHECK(FluxTargetFPS(120, YES) == 30);
        CHECK(FluxTargetFPS(0, YES) == 30);
        [NSApplication sharedApplication];
        NSBundle *bundle = [NSBundle bundleWithPath:[NSString stringWithUTF8String:argv[1]]];
        CHECK(bundle.principalClass);
        FluxRenderer *r = [[bundle classNamed:@"FluxRenderer"] shared];
        CHECK(r);
        render(r, 1440, 624, 24, @"build/rain.png");
        render(r, 512, 320, 16, @"build/tile.png");
        render(r, 5160, 2160, 32, nil);
        render(r, 2940, 1912, 32, nil);
        render(r, 1729, 977, 16, nil);
        benchmark(r);
        CHECK(NSScreen.screens.count);
        for (NSScreen *screen in NSScreen.screens) testWindow(bundle.principalClass, screen, NO);
        testWindow(bundle.principalClass, NSScreen.screens.firstObject, YES);
    }
    return 0;
}
