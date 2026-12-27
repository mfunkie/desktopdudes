#import <AppKit/AppKit.h>
#import "Render.h"
#import <QuartzCore/QuartzCore.h>

static NSString *const Pet = @"Pet";
static NSString *const PetSize = @"Size";
static NSString *const HideTyping = @"HideWhileTyping";
static NSString *const FullScreen = @"ShowInFullScreen";
static NSString *const Reduce = @"ReduceMotion";
static NSString *const Classic = @"ClassicArtwork";
static const CGFloat sizes[] = {32, 48, 68, 96};

@interface DudeView : NSView
@property dudes_Pose pose;
@property unsigned pet;
@property BOOL classic;
@property CGFloat size;
@end

@implementation DudeView
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGContextClearRect(ctx, dirty);
    // Apply a pale halo to the silhouette as a whole, including over dark apps.
    CGColorRef rim = CGColorCreateGenericGray(1, 0.88);
    CGContextSetShadowWithColor(ctx, CGSizeZero, 2.5, rim);
    CGColorRelease(rim);
    CGContextBeginTransparencyLayer(ctx, NULL);
    CGPoint center = CGPointMake(NSMidX(self.bounds) + _pose.x - round(_pose.x),
                                 NSMidY(self.bounds) + _pose.y - round(_pose.y));
    if (_classic) DrawClassic(ctx, center, _size, _pet, _pose);
    else DrawDude(ctx, center, _size, _pet, _pose);
    CGContextEndTransparencyLayer(ctx);
}
@end

static NSImage *Portrait(unsigned pet) {
    return [NSImage imageWithSize:NSMakeSize(29, 26) flipped:YES drawingHandler:^BOOL(__unused NSRect rect) {
        return DrawDude(NSGraphicsContext.currentContext.CGContext, NSMakePoint(13, 13), 24,
                        pet, (dudes_Pose){.side = 1});
    }];
}

// Only sample aggregate activity counters. No event taps, event contents or key codes.
typedef struct {
    uint32_t left, right, other, scroll, keys;
} Activity;

static Activity ReadActivity(BOOL watchTyping) {
    CGEventSourceStateID session = kCGEventSourceStateCombinedSessionState;
    return (Activity){
        CGEventSourceCounterForEventType(session, kCGEventLeftMouseDown),
        CGEventSourceCounterForEventType(session, kCGEventRightMouseDown),
        CGEventSourceCounterForEventType(session, kCGEventOtherMouseDown),
        CGEventSourceCounterForEventType(session, kCGEventScrollWheel),
        watchTyping ? CGEventSourceCounterForEventType(session, kCGEventKeyDown) : 0
    };
}

@interface DesktopDudes : NSObject <NSApplicationDelegate, NSMenuDelegate>
@end

@implementation DesktopDudes {
    NSStatusItem *_status;
    NSPanel *_panel;
    DudeView *_view;
    NSUserDefaults *_prefs;
    CADisplayLink *_displayLink;
    NSScreen *_linkedScreen;
    NSScreen *_screen;
    Activity _previous;
    dudes_State _state;
    BOOL _paused;
    BOOL _inMenu;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    _prefs = NSUserDefaults.standardUserDefaults;
    [_prefs registerDefaults:@{Pet:@0, PetSize:@1, HideTyping:@YES, FullScreen:@NO, Reduce:@NO}];
    _status = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    _status.button.image = [NSImage imageWithSystemSymbolName:@"pawprint.fill"
                                    accessibilityDescription:@"DesktopDudes"];
    _status.button.toolTip = @"DesktopDudes";

    _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 80, 80)
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.ignoresMouseEvents = YES;
    _panel.hidesOnDeactivate = NO;
    _panel.hasShadow = NO;
    _panel.animationBehavior = NSWindowAnimationBehaviorNone;
    _panel.level = NSStatusWindowLevel - 1;
    _panel.excludedFromWindowsMenu = YES;
    _view = [[DudeView alloc] initWithFrame:_panel.contentView.bounds];
    _panel.contentView = _view;
    [self configure];
    _status.menu = [self buildMenu];
}

- (void)configure {
    NSInteger index = [_prefs integerForKey:PetSize];
    _view.size = sizes[index >= 0 && index <= 3 ? index : 1];
    _view.classic = [_prefs boolForKey:Classic];
    _view.pet = (unsigned)[_prefs integerForKey:Pet];
    CGFloat edge = ceil(_view.size * 1.6 / 2) * 2;
    [_panel setContentSize:NSMakeSize(edge, edge)];
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorTransient | NSWindowCollectionBehaviorIgnoresCycle |
        NSWindowCollectionBehaviorCanJoinAllApplications |
        ([_prefs boolForKey:FullScreen] ? NSWindowCollectionBehaviorFullScreenAuxiliary
                                       : NSWindowCollectionBehaviorFullScreenPrimary);
    _state = (dudes_State){0};
    _previous = ReadActivity([_prefs boolForKey:HideTyping]);
    if (!_paused && !_inMenu) [self tick];
}

- (NSMenuItem *)item:(NSString *)title action:(SEL)action {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    item.target = self;
    return item;
}

- (void)addChoices:(NSArray<NSString *> *)choices key:(NSString *)key menu:(NSMenu *)menu {
    [choices enumerateObjectsUsingBlock:^(NSString *title, NSUInteger index, __unused BOOL *stop) {
        NSMenuItem *item = [self item:title action:@selector(choose:)];
        item.tag = index;
        item.representedObject = key;
        item.state = [self->_prefs integerForKey:key] == (NSInteger)index;
        if ([key isEqual:Pet]) {
            item.image = Portrait((unsigned)index);
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
            if (@available(macOS 27, *)) {
                item.preferredImageVisibility = NSMenuItemImageVisibilityVisible;
            }
#endif
        }
        [menu addItem:item];
    }];
}

- (NSMenu *)buildMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"DesktopDudes"];
    menu.delegate = self;
    [menu addItem:[NSMenuItem sectionHeaderWithTitle:@"DesktopDudes"]];
    [self addChoices:@[@"Pip the Cat", @"Maple the Fox", @"Mochi the Bunny"] key:Pet menu:menu];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *size = [self item:@"Size" action:NULL];
    size.submenu = [[NSMenu alloc] initWithTitle:@"Size"];
    [self addChoices:@[@"Small", @"Medium", @"Large", @"Extra Large"] key:PetSize menu:size.submenu];
    [menu addItem:size];
    for (NSArray *pair in @[@[@"Classic Artwork", Classic],
                            @[@"Hide While Typing", HideTyping],
                            @[@"Show in Full Screen", FullScreen],
                            @[@"Reduce Motion", Reduce]]) {
        NSMenuItem *item = [self item:pair[0] action:@selector(toggle:)];
        item.representedObject = pair[1];
        item.state = [_prefs boolForKey:pair[1]];
        [menu addItem:item];
    }
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:[self item:_paused ? @"Resume" : @"Pause" action:@selector(pause:)]];
    [menu addItemWithTitle:@"Quit DesktopDudes" action:@selector(terminate:) keyEquivalent:@"q"];
    return menu;
}

- (void)choose:(NSMenuItem *)item {
    [_prefs setInteger:item.tag forKey:item.representedObject];
    for (NSMenuItem *other in item.menu.itemArray) {
        if ([other.representedObject isEqual:item.representedObject]) other.state = other == item;
    }
    [self configure];
}

- (void)toggle:(NSMenuItem *)item {
    item.state = !item.state;
    [_prefs setBool:item.state == NSControlStateValueOn forKey:item.representedObject];
    [self configure];
}

- (void)pause:(NSMenuItem *)item {
    _paused = !_paused;
    item.title = _paused ? @"Resume" : @"Pause";
    _status.button.image = [NSImage imageWithSystemSymbolName:_paused ? @"pause.circle" : @"pawprint.fill"
                                    accessibilityDescription:@"DesktopDudes"];
    if (_paused) [self suspend];
    else [self configure];
}

- (void)suspend {
    [_displayLink invalidate];
    _displayLink = nil;
    _linkedScreen = nil;
    [_panel orderOut:nil];
}

- (void)menuWillOpen:(NSMenu *)menu {
    _inMenu = YES;
    [self suspend];
}

- (void)menuDidClose:(NSMenu *)menu {
    _inMenu = NO;
    if (!_paused) [self configure];
}

- (void)schedule:(float)fps {
    NSScreen *screen = _screen ?: NSScreen.mainScreen;
    if (_linkedScreen != screen) {
        [_displayLink invalidate];
        _linkedScreen = screen;
        _displayLink = [screen displayLinkWithTarget:self selector:@selector(displayFrame:)];
        [_displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    float target = MIN(fps, MAX(1, screen.maximumFramesPerSecond));
    if (_displayLink.preferredFrameRateRange.preferred != target) {
        _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(MIN(60, target),target,target);
    }
}

- (void)displayFrame:(CADisplayLink *)link { [self tick]; }

- (void)tick {
    NSPoint mouse = NSEvent.mouseLocation;
    if (!_screen || !NSPointInRect(mouse, _screen.frame)) {
        NSScreen *previousScreen = _screen;
        _screen = nil;
        // At an outer edge mouseLocation can equal NSMaxY or NSMaxX.
        // Prefer the half-open hit when displays share an edge.
        for (NSScreen *screen in NSScreen.screens) {
            if (NSPointInRect(mouse, screen.frame)) { _screen = screen; break; }
            if (NSPointInRect(mouse, NSInsetRect(screen.frame, -0.5, -0.5))) _screen = screen;
        }
        if (_screen != previousScreen) _state.ready = false;
        if (!_screen) {
            [_panel orderOut:nil];
            [self schedule:10];
            return;
        }
    }

    double now = NSProcessInfo.processInfo.systemUptime;
    BOOL hideTyping = [_prefs boolForKey:HideTyping];
    Activity current = ReadActivity(hideTyping);
    bool click = current.left != _previous.left || current.right != _previous.right ||
                 current.other != _previous.other;
    bool scroll = current.scroll != _previous.scroll;
    bool typed = current.keys != _previous.keys;
    _previous = current;

    NSRect frame = _screen.frame;
    dudes_Sample sample = {
        .time = now, .x = mouse.x, .y = mouse.y, .left = NSMinX(frame), .right = NSMaxX(frame),
        .bottom = NSMinY(frame), .top = NSMaxY(frame), .size = _view.size,
        .clicked = click, .scrolled = scroll, .typed = typed,
        .reduced = [_prefs boolForKey:Reduce] || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion
    };
    dudes_Pose pose = dude_step(&_state, &sample);
    if (blood_last_trap_code()) {
        NSLog(@"Motion failed: %s", blood_last_trap_msg());
        [self suspend];
        return;
    }
    if (pose.hidden) {
        if (_panel.visible) [_panel orderOut:nil];
        [self schedule:20];
        return;
    }

    NSPoint origin = NSMakePoint(round(pose.x - NSWidth(_panel.frame) / 2),
                                 round(pose.y - NSHeight(_panel.frame) / 2));
    if (!NSEqualPoints(origin, _panel.frame.origin)) [_panel setFrameOrigin:origin];
    _view.pose = pose;
    _view.needsDisplay = YES;
    if (!_panel.visible) [_panel orderFrontRegardless];
    bool active = now - _state.last_active < 0.8 || pose.spin > 0 || pose.dizzy > 0 ||
                  (pose.sleep > 0 && pose.sleep < 1) || (pose.sit > 0 && pose.sit < 1);
    [self schedule:active ? 120 : (pose.sleep == 1 ? 15 : 30)];
}

- (void)applicationDidChangeScreenParameters:(NSNotification *)notification {
    _screen = nil;
    if (!_inMenu && !_paused) [self tick];
}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) DesktopDudes *delegate = [[DesktopDudes alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
