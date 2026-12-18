#import <ScreenSaver/ScreenSaver.h>
#import <QuartzCore/QuartzCore.h>
#import <IOKit/ps/IOPowerSources.h>
#import "FluxRenderer.h"
#import "FluxTiming.h"

@interface MatrixFluxView : ScreenSaverView
- (void)step:(CADisplayLink *)link;
@end

// A display link retains its target. The host can discard a view without
// a matching stop, so the target must not retain the screen saver.
@interface FluxClock : NSObject
@property(nonatomic, weak) MatrixFluxView *owner;
@end
@implementation FluxClock
- (void)step:(CADisplayLink *)link {
    MatrixFluxView *view = self.owner;
    if (view) [view step:link];
    else [link invalidate];
}
@end

@implementation MatrixFluxView {
    CAMetalLayer *_surface;
    FluxRenderer *_renderer;
    uint32_t _seed;
    CFTimeInterval _start;
    CGFloat _scale;
    CADisplayLink *_link;
    CFTimeInterval _lastTick;
    CFTimeInterval _lastTarget;
    CFTimeInterval _nextPolicyCheck;
    float _targetFPS;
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
    [self detachClock];
    if (_active) [self attachClock];
    [self fitSurface];
}

- (void)layout {
    [super layout];
    [self fitSurface];
}

- (BOOL)conservingPower {
    if (NSProcessInfo.processInfo.lowPowerModeEnabled) return YES;
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    if (!info) return YES;
    CFStringRef source = IOPSGetProvidingPowerSourceType(info);
    BOOL conserve = !source || !CFEqual(source, CFSTR(kIOPMACPowerKey));
    CFRelease(info);
    return conserve;
}

- (void)refreshPolicy:(CFTimeInterval)now {
    // Recheck on cable, display or Low Power Mode changes without querying
    // IOKit on every frame. Reconfiguration leaves the animation epoch intact.
    if (now < _nextPolicyCheck) return;
    _nextPolicyCheck = now + 2.0;
    float rate = FluxTargetFPS((int)self.window.screen.maximumFramesPerSecond,
                               [self conservingPower]);
    if (rate == _targetFPS) return;
    _targetFPS = rate;
    _link.preferredFrameRateRange = CAFrameRateRangeMake(rate, rate, rate);
}

- (void)attachClock {
    if (self.isPreview || !self.window || _link) return;
    FluxClock *clock = [FluxClock new];
    clock.owner = self;
    _link = [self displayLinkWithTarget:clock selector:@selector(step:)];
    _lastTick = _lastTarget = _nextPolicyCheck = 0;
    _targetFPS = 0;
    [self refreshPolicy:CACurrentMediaTime()];
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)detachClock {
    [_link invalidate];
    _link = nil;
}

- (void)startAnimation {
    if (_active) return;
    [super startAnimation];
    _active = YES;
    _start = CACurrentMediaTime();
    [self attachClock];
    [self renderAt:_start];
}

- (void)stopAnimation {
    _active = NO;
    [self detachClock];
    [super stopAnimation];
}

- (void)step:(CADisplayLink *)link {
    if (link != _link || !_active) return;
    _lastTick = CACurrentMediaTime();
    [self refreshPolicy:_lastTick];
    // The OS may deliver a faster cadence than requested.
    CFTimeInterval target = link.targetTimestamp;
    if (target > _lastTarget && target - _lastTarget < 0.9 / _targetFPS) return;
    _lastTarget = target;
    [self renderAt:target];
}

- (void)animateOneFrame {
    // The system timer still drives previews and hosts without display ticks.
    CFTimeInterval now = CACurrentMediaTime();
    if (!_link || now - MAX(_lastTick, _start) > 0.1) [self renderAt:now];
}

- (void)renderAt:(CFTimeInterval)timestamp {
    if (!_active || !self.window || NSIsEmptyRect(self.bounds)) return;
    @autoreleasepool {
        [self fitSurface];
        id<CAMetalDrawable> drawable = [_surface nextDrawable];
        if (!drawable) return;
        CGFloat points = self.isPreview ? MAX(5, MIN(16, self.bounds.size.width / 52)) : 16;
        id<MTLCommandBuffer> frame = [_renderer encode:drawable.texture
                                                pitch:round(points * _scale)
                                                 time:MAX(0, timestamp - _start)
                                                 seed:_seed];
        [frame presentDrawable:drawable];
        [frame commit];
    }
}
@end
