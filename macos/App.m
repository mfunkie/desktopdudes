#import <AppKit/AppKit.h>
#import "Render.h"
#import <QuartzCore/QuartzCore.h>

static NSString *const Pet = @"Pet";
static NSString *const Mode = @"Mode";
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
    CGPoint center = CGPointMake(NSMidX(self.bounds) + _pose.x - round(_pose.x),
                                 NSMidY(self.bounds) - (_pose.perched ? _pose.y - round(_pose.y) : round(_pose.y) - _pose.y));
    CGContextSaveGState(ctx);
    ClipDude(ctx, center, _size, _pose);
    // Apply a pale halo to the silhouette as a whole, including over dark apps.
    CGColorRef rim = CGColorCreateGenericGray(1, 0.88);
    CGContextSetShadowWithColor(ctx, CGSizeZero, 2.5, rim);
    CGColorRelease(rim);
    CGContextBeginTransparencyLayer(ctx, NULL);
    if (_classic) DrawClassic(ctx, center, _size, _pet, _pose);
    else DrawDude(ctx, center, _size, _pet, _pose);
    CGContextEndTransparencyLayer(ctx);
    CGContextRestoreGState(ctx);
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

static uint32_t CountKeys(void) {
    return CGEventSourceCounterForEventType(kCGEventSourceStateCombinedSessionState, kCGEventKeyDown);
}

static Activity ReadActivity(BOOL watchTyping) {
    CGEventSourceStateID session = kCGEventSourceStateCombinedSessionState;
    return (Activity){
        CGEventSourceCounterForEventType(session, kCGEventLeftMouseDown),
        CGEventSourceCounterForEventType(session, kCGEventRightMouseDown),
        CGEventSourceCounterForEventType(session, kCGEventOtherMouseDown),
        CGEventSourceCounterForEventType(session, kCGEventScrollWheel),
        watchTyping ? CountKeys() : 0
    };
}

// Positions and sizes only. Never read a window's title, owner's name or contents.
enum { MaxLedges = 128 };
static const uint32_t DockLedge = 0xFFFFFFFF;

static bool ReadBounds(NSDictionary *info, dudes_Ledge *ledge) {
    CGRect r;
    if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)info[(id)kCGWindowBounds], &r)) return false;
    // Window lists measure down from the top of the primary display. AppKit measures up.
    CGFloat height = NSMaxY(NSScreen.screens.firstObject.frame);
    *ledge = (dudes_Ledge){
        .id = [info[(id)kCGWindowNumber] unsignedIntValue], .left = CGRectGetMinX(r), .right = CGRectGetMaxX(r),
        .top = height - CGRectGetMinY(r), .bottom = height - CGRectGetMaxY(r)
    };
    return true;
}

// macOS doesn't share the Dock's width without Accessibility access, so estimate it from
// the number of icons. Err on the narrow side: better a step in than a paw in the air.
static bool ReadDock(NSScreen *screen, dudes_Ledge *ledge) {
    NSRect frame = screen.frame, visible = screen.visibleFrame;
    CGFloat height = NSMinY(visible) - NSMinY(frame);
    if (height < 16) return false;
    NSUserDefaults *dock = [[NSUserDefaults alloc] initWithSuiteName:@"com.apple.dock"];
    NSArray *apps = [dock arrayForKey:@"persistent-apps"], *others = [dock arrayForKey:@"persistent-others"];
    NSMutableSet *icons = [NSMutableSet setWithObject:@"com.apple.finder"];
    for (NSDictionary *app in apps) {
        NSString *name = app[@"tile-data"][@"bundle-identifier"];
        [icons addObject:name ?: app];
    }
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.activationPolicy == NSApplicationActivationPolicyRegular && app.bundleIdentifier) [icons addObject:app.bundleIdentifier];
    }
    double tile = [dock doubleForKey:@"tilesize"];
    if (tile < 16) tile = height - 20;
    double width = fmin((icons.count + others.count + 1) * tile * 1.08, NSWidth(frame) * 0.94);
    *ledge = (dudes_Ledge){.id = DockLedge, .left = NSMidX(frame) - width/2, .right = NSMidX(frame) + width/2,
                           .bottom = NSMinY(frame), .top = NSMinY(visible) - 4};
    return true;
}

@interface DesktopDudes : NSObject <NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation>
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
    BOOL _following;
    dudes_Life _life;
    dudes_Ledge _ledges[MaxLedges];
    dudes_Ledge _dock;
    size_t _ledgeCount;
    dudes_Ledge _den;
    double _denRead;
    double _ledgesRead, _dockRead, _pointerLeft, _lastFade;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    _prefs = NSUserDefaults.standardUserDefaults;
    [_prefs registerDefaults:@{Mode:@0, Pet:@0, PetSize:@1, HideTyping:@YES, FullScreen:@NO, Reduce:@NO}];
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
    _life.seed = arc4random_uniform(2147483646) + 1;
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
    BOOL following = [_prefs integerForKey:Mode] == 1;
    if (following != _following) {
        _following = following;
        _life = (dudes_Life){.seed = arc4random_uniform(2147483646) + 1};
        _state = (dudes_State){0};
        _screen = nil;
        _panel.alphaValue = 1;
    }
    _previous = ReadActivity([_prefs boolForKey:HideTyping]);
    if (_following) {
        // Pick up where it was, and run over from there.
        _state.ready = false;
    }
    if (!_paused && (!_inMenu || !_following)) [self tick];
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
    [self addChoices:@[@"Explore Windows", @"Follow Pointer"] key:Mode menu:menu];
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
    if (_following) [self suspend];
}

- (void)menuDidClose:(NSMenu *)menu {
    _inMenu = NO;
    if (!_paused && _following) [self configure];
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

- (void)readLedges:(double)now {
    // The window it's on can be dragged at any moment, so look at that one every frame.
    if (now - _ledgesRead < 0.1) {
        uint32_t held = _life.mode == 5 || _life.mode == 6 || _life.mode == 7 ? _life.target : _life.on;
        if (held == 0 || held == DockLedge) return;
        const void *ids[] = {(const void *)(uintptr_t)held};
        CFArrayRef list = CFArrayCreate(NULL, ids, 1, NULL);
        NSArray *found = CFBridgingRelease(CGWindowListCreateDescriptionFromArray(list));
        CFRelease(list);
        dudes_Ledge fresh;
        if (!found.count || !ReadBounds(found.firstObject, &fresh)) return;
        for (size_t i = 0; i < _ledgeCount; i++) if (_ledges[i].id == held) _ledges[i] = fresh;
        return;
    }
    _ledgesRead = now;
    _ledgeCount = 0;
    if (now - _dockRead > 5) {
        _dockRead = now;
        if (!ReadDock(_screen, &_dock)) _dock.id = 0;
    }
    if (_dock.id) _ledges[_ledgeCount++] = _dock;
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    NSRect frame = _screen.frame;
    for (NSDictionary *info in windows) {
        if (_ledgeCount == MaxLedges) break;
        dudes_Ledge ledge;
        if ([info[(id)kCGWindowLayer] intValue] != 0 || [info[(id)kCGWindowAlpha] doubleValue] < 0.1 ||
            [info[(id)kCGWindowOwnerPID] intValue] == getpid() || !ReadBounds(info, &ledge)) continue;
        if (ledge.right - ledge.left < 100 || ledge.top - ledge.bottom < 40) continue;
        // A full screen window has the display to itself, without the Dock.
        if (_dock.id && _ledges[0].id == DockLedge && ledge.left <= NSMinX(frame) && ledge.right >= NSMaxX(frame) &&
            ledge.bottom <= NSMinY(frame) && ledge.top >= NSMaxY(frame)) {
            _ledges[0] = ledge;
            continue;
        }
        _ledges[_ledgeCount++] = ledge;
    }
}

// Only while you type, so the pet can hide: where is the window in front?
// Its position and size, never its title or contents.
- (void)readDen:(double)now {
    if (_den.id && now - _denRead < 0.1) {
        const void *ids[] = {(const void *)(uintptr_t)_den.id};
        CFArrayRef list = CFArrayCreate(NULL, ids, 1, NULL);
        NSArray *found = CFBridgingRelease(CGWindowListCreateDescriptionFromArray(list));
        CFRelease(list);
        dudes_Ledge fresh;
        if (found.count && ReadBounds(found.firstObject, &fresh)) _den = fresh;
        return;
    }
    if (now - _denRead < 0.1) return;
    _denRead = now;
    _den = (dudes_Ledge){0};
    pid_t front = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    for (NSDictionary *info in windows) {
        dudes_Ledge ledge;
        if ([info[(id)kCGWindowOwnerPID] intValue] != front || [info[(id)kCGWindowLayer] intValue] != 0 ||
            [info[(id)kCGWindowAlpha] doubleValue] < 0.1 || !ReadBounds(info, &ledge)) continue;
        if (ledge.right - ledge.left < 160 || ledge.top - ledge.bottom < 100) continue;
        _den = ledge;
        return;
    }
}

- (NSScreen *)screenAt:(NSPoint)point {
    for (NSScreen *screen in NSScreen.screens) if (NSPointInRect(point, screen.frame)) return screen;
    return nil;
}

// Fade under the pointer, so the pet never hides what you're about to click.
- (bool)fade:(bool)under at:(double)now {
    double want = under ? 0.25 : 1;
    double alpha = _panel.alphaValue + (want - _panel.alphaValue) * fmin(1, (now - _lastFade) * 10);
    _lastFade = now;
    if (fabs(want - alpha) < 0.02) alpha = want;
    if (alpha != _panel.alphaValue) _panel.alphaValue = alpha;
    return alpha == want;
}

- (void)roam {
    double now = NSProcessInfo.processInfo.systemUptime;
    NSPoint mouse = NSEvent.mouseLocation;
    NSScreen *near = [self screenAt:mouse];
    if (!_screen) {
        _screen = near ?: NSScreen.mainScreen;
        _dockRead = _ledgesRead = 0;
        _pointerLeft = now;
    }
    if (!_screen) { [self schedule:10]; return; }
    // Once the pointer has settled on another display, drop in over there.
    if (!near || near == _screen) _pointerLeft = now;
    else if (now - _pointerLeft > 8 && _life.mode == 0 && !_life.shy.hiding) {
        _screen = near;
        _life.ready = false;
        _dockRead = _ledgesRead = 0;
        _pointerLeft = now;
    }
    [self readLedges:now];
    uint32_t keys = [_prefs boolForKey:HideTyping] ? CountKeys() : 0;
    bool typed = keys != _previous.keys;
    _previous.keys = keys;
    if (typed || _life.shy.hiding) [self readDen:now];
    NSRect frame = _screen.frame, visible = _screen.visibleFrame;
    bool reduced = [_prefs boolForKey:Reduce] || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    dudes_Sample sample = {
        .time = now, .x = mouse.x, .y = mouse.y, .left = NSMinX(visible), .right = NSMaxX(visible),
        .bottom = NSMinY(frame) + 3, .top = NSMaxY(visible), .size = _view.size, .reduced = reduced, .typed = typed,
        .den = _den.id, .den_left = _den.left, .den_right = _den.right, .den_bottom = _den.bottom, .den_top = _den.top
    };
    dudes_Pose pose = dude_explore(&_life, &sample, _ledges, _ledgeCount);
    if (blood_last_trap_code()) {
        NSLog(@"Exploring failed: %s", blood_last_trap_msg());
        [self suspend];
        return;
    }
    NSPoint origin = NSMakePoint(round(pose.x) - NSWidth(_panel.frame)/2, round(pose.y) - NSHeight(_panel.frame)/2);
    if (!NSEqualPoints(origin, _panel.frame.origin)) [_panel setFrameOrigin:origin];
    bool faded = [self fade:!_life.shy.hiding && hypot(mouse.x - pose.x, mouse.y - pose.y) < _view.size * 0.6 at:now];
    _view.pose = pose;
    _view.needsDisplay = YES;
    if (!_panel.visible) [_panel orderFrontRegardless];
    bool hiding = _life.shy.hiding;
    bool still = !hiding && _life.mode == 0 && now - _life.since > 0.8 && now > _life.ride_until && faded && pose.dizzy == 0;
    [self schedule:hiding ? 120 : !still ? 60 : (reduced ? 10 : (pose.sleep == 1 ? 12 : 30))];
}

- (void)tick {
    if (!_following) {
        [self roam];
        return;
    }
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

    if (typed || _state.hiding) [self readDen:now];
    NSRect frame = _screen.frame;
    dudes_Sample sample = {
        .time = now, .x = mouse.x, .y = mouse.y, .left = NSMinX(frame), .right = NSMaxX(frame),
        .bottom = NSMinY(frame), .top = NSMaxY(frame), .size = _view.size,
        .den = _den.id, .den_left = _den.left, .den_right = _den.right, .den_bottom = _den.bottom, .den_top = _den.top,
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
    // A tap brings its paw to the pointer on purpose. Anything else in the way fades.
    bool faded = [self fade:pose.reach == 0 && !_state.hiding && hypot(mouse.x - pose.x, mouse.y - pose.y) < _view.size * 0.5 at:now];
    _view.pose = pose;
    _view.needsDisplay = YES;
    if (!_panel.visible) [_panel orderFrontRegardless];
    bool active = !faded || _state.running || _state.hiding || _state.noticed > 0 || now - _state.stopped < 0.8 ||
                  now - _state.last_active < 0.8 || pose.spin > 0 || pose.dizzy > 0 ||
                  (pose.sleep > 0 && pose.sleep < 1) || (pose.sit > 0 && pose.sit < 1);
    [self schedule:active ? 120 : (pose.sleep == 1 ? 15 : 30)];
}

- (void)applicationDidChangeScreenParameters:(NSNotification *)notification {
    _screen = nil;
    if ((!_inMenu || !_following) && !_paused) [self tick];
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
