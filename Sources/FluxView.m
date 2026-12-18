#import <ScreenSaver/ScreenSaver.h>
#import <QuartzCore/QuartzCore.h>
#import "FluxRenderer.h"

@interface MatrixFluxView : ScreenSaverView
@end

@implementation MatrixFluxView {
    CAMetalLayer *_surface;
    FluxRenderer *_renderer;
    uint32_t _seed;
    CFTimeInterval _start;
    CGFloat _scale;
    BOOL _active;
    BOOL _sizing;
}

- (instancetype)initWithFrame:(NSRect)frame isPreview:(BOOL)preview {
    if (!(self = [super initWithFrame:frame isPreview:preview])) return nil;
    _renderer = FluxRenderer.shared;
    if (!_renderer) return nil;
    _seed = arc4random();
    self.animationTimeInterval = 1.0 / 30.0;
    self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.wantsLayer = YES;
    self.layer.backgroundColor = NSColor.blackColor.CGColor;
    self.layer.masksToBounds = NO;
    _surface = [CAMetalLayer layer];
    _surface.device = _renderer.device;
    _surface.pixelFormat = MTLPixelFormatBGRA8Unorm;
    _surface.framebufferOnly = YES;
    _surface.opaque = YES;
    _surface.maximumDrawableCount = 3;
    [self.layer addSublayer:_surface];
    return self;
}

// ScreenSaverEngine can attach a laptop-sized view to a wider display.
// Use the actual host, never the main display or a process-wide cached size.
- (void)fitSurface {
    if (!_surface || _sizing) return;
    _sizing = YES;
    NSWindow *window = self.window;
    NSSize size = self.bounds.size;
    if (window && !self.isPreview) {
        NSSize host = window.contentView.bounds.size;
        if (host.width > 0 && host.height > 0) size = host;
        if (window.screen && (window.styleMask == NSWindowStyleMaskBorderless ||
                              (window.styleMask & NSWindowStyleMaskFullScreen))) {
            NSSize screen = window.screen.frame.size;
            size.width = MAX(size.width, screen.width);
            size.height = MAX(size.height, screen.height);
        }
        if (self.superview && NSEqualPoints(self.frame.origin, NSZeroPoint) &&
            !NSEqualSizes(self.frame.size, self.superview.bounds.size)) {
            [self setFrameSize:self.superview.bounds.size];
        }
    }
    CGFloat scale = window ? window.backingScaleFactor : 1;
    CGSize pixels = CGSizeMake(round(size.width * scale), round(size.height * scale));
    if (pixels.width > 0 && pixels.height > 0 &&
        (scale != _scale || !CGSizeEqualToSize(_surface.drawableSize, pixels) ||
         !CGSizeEqualToSize(_surface.frame.size, size))) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _scale = scale;
        _surface.contentsScale = scale;
        _surface.frame = (CGRect){CGPointZero, size};
        _surface.drawableSize = pixels;
        [CATransaction commit];
    }
    _sizing = NO;
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self fitSurface];
}

- (void)layout {
    [super layout];
    [self fitSurface];
}

- (void)startAnimation {
    if (_active) return;
    [super startAnimation];
    _active = YES;
    _start = CACurrentMediaTime();
    [self animateOneFrame];
}

- (void)stopAnimation {
    _active = NO;
    [super stopAnimation];
}

- (void)animateOneFrame {
    if (!_active || !self.window || NSIsEmptyRect(self.bounds)) return;
    @autoreleasepool {
        [self fitSurface];
        id<CAMetalDrawable> drawable = [_surface nextDrawable];
        if (!drawable) return;
        CGFloat points = self.isPreview ? MAX(5, MIN(16, self.bounds.size.width / 52)) : 16;
        id<MTLCommandBuffer> frame = [_renderer encode:drawable.texture
                                                pitch:round(points * _scale)
                                                 time:CACurrentMediaTime() - _start
                                                 seed:_seed];
        [frame presentDrawable:drawable];
        [frame commit];
    }
}
@end
