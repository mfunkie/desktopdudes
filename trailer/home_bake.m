// Bakes the footage for "Somebody Lives Here", the DesktopDudes trailer. The app's own engine
// (dude_explore) acts and its renderer (DrawDude) draws. The scenes below only give direction:
// go there, sit down, look at the pointer. Built on trailer/bake.m from the first trailer.
//
// Each clip is a ProRes 4444 movie with alpha, plus a 120 Hz track the Bloodshot film reads:
// pointer x, y, pet x, y, press, then x, y, width, height and visibility for four windows, then
// one number the scene chooses (how far a page has scrolled, or which menu row is lit).
// Stage coordinates are the film's: 960 x 540 points, +Y down.
#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import "Render.h"

static const double FPS = 60, SIM = 120;
static const int DENSE = 3, WINDOWS = 4;
static NSString *gOut;

typedef struct { double t, x, y, bow; } Key; // bow: sideways arc as a fraction of the distance
static double jerk(double u) { u = fmin(1, fmax(0, u)); return u*u*u*(10 + u*(-15 + 6*u)); }
static double smooth(double a, double b, double t) { double u = fmin(1, fmax(0, (t-a)/(b-a))); return u*u*(3-2*u); }
static CGPoint along(const Key *k, int n, double t) {
    if (t <= k[0].t) return CGPointMake(k[0].x, k[0].y);
    for (int i = 1; i < n; i++) if (t < k[i].t) {
        double u = jerk((t - k[i-1].t) / (k[i].t - k[i-1].t));
        double dx = k[i].x - k[i-1].x, dy = k[i].y - k[i-1].y, b = k[i].bow * 4*u*(1-u);
        return CGPointMake(k[i-1].x + dx*u - dy*b, k[i-1].y + dy*u + dx*b);
    }
    return CGPointMake(k[n-1].x, k[n-1].y);
}

// ---------------------------------------------------------------- movie writer
typedef struct {
    CFTypeRef writer, input, adaptor;
    int px;
} Movie;

static Movie openMovie(NSString *name, int px) {
    NSURL *url = [NSURL fileURLWithPath:[gOut stringByAppendingPathComponent:[name stringByAppendingString:@".mov"]]];
    [NSFileManager.defaultManager removeItemAtURL:url error:NULL];
    NSError *error = nil;
    AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeQuickTimeMovie error:&error];
    if (!w) { NSLog(@"%@", error); exit(1); }
    AVAssetWriterInput *in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey: AVVideoCodecTypeAppleProRes4444, AVVideoWidthKey: @(px), AVVideoHeightKey: @(px),
        AVVideoColorPropertiesKey: @{
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2 }}];
    in.expectsMediaDataInRealTime = NO;
    AVAssetWriterInputPixelBufferAdaptor *ad = [AVAssetWriterInputPixelBufferAdaptor
        assetWriterInputPixelBufferAdaptorWithAssetWriterInput:in sourcePixelBufferAttributes:@{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
            (id)kCVPixelBufferWidthKey: @(px), (id)kCVPixelBufferHeightKey: @(px),
            (id)kCVPixelBufferIOSurfacePropertiesKey: @{} }];
    [w addInput:in];
    if (![w startWriting]) { NSLog(@"%@", w.error); exit(1); }
    [w startSessionAtSourceTime:kCMTimeZero];
    return (Movie){CFBridgingRetain(w), CFBridgingRetain(in), CFBridgingRetain(ad), px};
}

// Draw at twice the size, then filter down: the app's renderer only
// supersamples small sprites.
static void addFrame(Movie m, int index, double sizePx, unsigned pet, dudes_Pose pose, double halo, bool blank) {
    AVAssetWriterInput *in = (__bridge id)m.input;
    AVAssetWriterInputPixelBufferAdaptor *ad = (__bridge id)m.adaptor;
    while (!in.readyForMoreMediaData) usleep(500);
    CVPixelBufferRef buffer = NULL;
    CVPixelBufferPoolCreatePixelBuffer(NULL, ad.pixelBufferPool, &buffer);
    CVPixelBufferLockBaseAddress(buffer, 0);
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef out = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(buffer), m.px, m.px, 8,
        CVPixelBufferGetBytesPerRow(buffer), rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGContextClearRect(out, CGRectMake(0, 0, m.px, m.px));
    if (!blank) {
        int big = m.px * 2;
        CGContextRef ctx = CGBitmapContextCreate(NULL, big, big, 8, 0, rgb,
            (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
        CGContextTranslateCTM(ctx, 0, big);
        CGContextScaleCTM(ctx, 1, -1);
        ClipDude(ctx, CGPointMake(m.px, m.px), sizePx * 2, pose);
        if (halo > 0) { // DudeView's pale rim
            CGColorRef rim = CGColorCreateGenericGray(1, 0.88);
            CGContextSetShadowWithColor(ctx, CGSizeZero, halo * 2, rim);
            CGColorRelease(rim);
            CGContextBeginTransparencyLayer(ctx, NULL);
        }
        if (!DrawDude(ctx, CGPointMake(m.px, m.px), sizePx * 2, pet, pose)) exit(1);
        if (halo > 0) CGContextEndTransparencyLayer(ctx);
        CGImageRef image = CGBitmapContextCreateImage(ctx);
        CGContextSetInterpolationQuality(out, kCGInterpolationHigh);
        CGContextDrawImage(out, CGRectMake(0, 0, m.px, m.px), image);
        CGImageRelease(image);
        CGContextRelease(ctx);
    }
    CGContextRelease(out);
    CGColorSpaceRelease(rgb);
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    if (![ad appendPixelBuffer:buffer withPresentationTime:CMTimeMake(index, (int)FPS)]) {
        NSLog(@"append failed: %@", ((__bridge AVAssetWriter *)m.writer).error); exit(1);
    }
    CVPixelBufferRelease(buffer);
}

static void closeMovie(Movie m) {
    AVAssetWriter *w = CFBridgingRelease(m.writer);
    [(__bridge AVAssetWriterInput *)m.input markAsFinished];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [w finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    CFRelease(m.input); CFRelease(m.adaptor);
    if (w.status != AVAssetWriterStatusCompleted) { NSLog(@"%@", w.error); exit(1); }
}


// ---------------------------------------------------------------- direction
enum { RESTING, WALKING, STARTLED, FALLING, CROUCHING, LEAPING, CLIMBING, MANTLING, PEEKING };
enum { TO_REST, TO_LEAP, TO_CLIMB, TO_DROP };
enum { STANDING, SITTING, NAPPING };
typedef struct { double x, y, w, h, shown; } Win;
typedef struct {
    double t, now, size;
    bool blank;
    double press;
    CGPoint pointer;
    Win win[4];           // front to back. id is index + 1
    dudes_Life *life;
    dudes_State *state;
    bool follow, clicked, scrolled, typed; // Follow Pointer mode, and what the hands are doing
    unsigned pet;
    double extra;
} Scene;
typedef void (^Direct)(Scene *s);

static bool at(Scene *s, double t) { return fabs(s->t - t) < 0.5 / SIM; }

static void walkTo(Scene *s, double x, unsigned plan, double speed) {
    dudes_Life *l = s->life;
    l->mode = WALKING; l->since = s->now; l->plan = plan; l->speed = speed;
    l->goal = x - s->win[l->on - 1].x;
}
static void comfort(Scene *s, unsigned how) {
    s->life->mode = RESTING; s->life->since = s->now; s->life->comfort = how; s->life->until = s->now + 1000;
}
// Begin the scene already settled on a window.
static void place(Scene *s, unsigned id, double x, unsigned how, double facing) {
    Win w = s->win[id-1];
    *s->life = (dudes_Life){ .ready = true, .time = s->now - 1/SIM, .seed = 7, .x = x, .y = 540 - w.y + 0.36*s->size,
        .on = id, .along = x - w.x, .face = facing, .facing = facing, .last_active = s->now,
        .ride_x = w.x, .ride_y = 540 - w.y, .sit = how != STANDING, .nap = how == NAPPING };
    s->life->ride.mouse_x = w.x;
    comfort(s, how);
}

static void shoot(NSString *name, double duration, double size, unsigned pet, Direct direct) {
    int box = (int)(ceil(size * 1.7 / 2) * 2) * DENSE;
    Movie m = openMovie(name, box);
    NSMutableString *track = [NSMutableString string];
    dudes_Life life = {0};
    dudes_State state = {0};
    Scene s = {.size = size, .life = &life, .state = &state, .pet = pet};
    int steps = (int)round(duration * SIM);
    unsigned last = 99;
    const char *modes[] = {"rest","walk","startled","fall","crouch","leap","climb","mantle","peek"};
    printf("%s:", name.UTF8String);
    for (int i = 0; i <= steps; i++) {
        s.t = i / SIM; s.now = 1000 + s.t; s.press = 0;
        s.clicked = s.scrolled = s.typed = false;
        direct(&s);
        // Decisions are the scene's to make, not the pet's.
        if (life.mode == RESTING && life.until < s.now + 0.5) life.until = s.now + 0.5;
        dudes_Ledge ledges[4];
        size_t n = 0;
        for (int j = 0; j < WINDOWS; j++) if (s.win[j].shown > 0.5) {
            Win w = s.win[j];
            ledges[n++] = (dudes_Ledge){.id = j+1, .left = w.x, .right = w.x + w.w, .top = 540 - w.y, .bottom = 540 - w.y - w.h};
        }
        dudes_Sample in = {.time = s.now, .x = s.pointer.x, .y = 540 - s.pointer.y, .left = -200, .right = 1160,
                           .bottom = -300, .top = 514, .size = size};
        if (s.win[0].shown > 0.5) { // what a pet beside the pointer hides behind while you type
            Win w = s.win[0];
            in.den = 1; in.den_left = w.x; in.den_right = w.x + w.w; in.den_top = 540 - w.y; in.den_bottom = 540 - w.y - w.h;
        }
        in.clicked = s.clicked; in.scrolled = s.scrolled; in.typed = s.typed;
        dudes_Pose pose = s.follow ? dude_step(&state, &in) : dude_explore(&life, &in, ledges, n);
        if (blood_last_trap_code()) { NSLog(@"%s", blood_last_trap_msg()); exit(1); }
        if (!s.follow && life.mode != last) printf(" %.2f %s@%.0f,%.0f", s.t, modes[life.mode], pose.x, 540 - pose.y);
        last = life.mode;
        [track appendFormat:@"%.3f %.3f %.3f %.3f %.3f", s.pointer.x, s.pointer.y, pose.x, 540 - pose.y, s.press];
        for (int j = 0; j < WINDOWS; j++) [track appendFormat:@" %.3f %.3f %g %g %.3f", s.win[j].x, s.win[j].y, s.win[j].w, s.win[j].h, s.win[j].shown];
        [track appendFormat:@" %.3f\n", s.extra];
        if (i % 2 == 0 && i < steps) @autoreleasepool { addFrame(m, i/2, size * DENSE, s.pet, pose, 3 * DENSE, s.blank || pose.hidden); }
    }
    printf("\n");
    closeMovie(m);
    [track writeToFile:[gOut stringByAppendingFormat:@"/%@.trk", name] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

static double click(double when, double t) { return smooth(when-0.06, when, t) * (1 - smooth(when+0.04, when+0.16, t)); }

static void art(void);

int main(int argc, const char **argv) { @autoreleasepool {
    if (argc < 2) { fprintf(stderr, "usage: bake <output directory> [scene...]\n"); return 2; }
    gOut = @(argv[1]);
    [NSFileManager.defaultManager createDirectoryAtPath:gOut withIntermediateDirectories:YES attributes:nil error:NULL];
    bool (^want)(const char *) = ^bool(const char *name) {
        if (argc == 2) return true;
        for (int i = 2; i < argc; i++) if (!strcmp(argv[i], name)) return true;
        return false;
    };
    if (want("art")) art();

    // 1. A late desktop, and somebody drops in.
    if (want("arrive")) shoot(@"arrive", 9.6, 104, 0, ^(Scene *s) {
        static const Key path[] = {{0,520,392,0},{.5,520,392,0},{1.5,410,330,.12},{2.0,410,330,0},{2.9,430,424,-.12},{4.85,430,424,0},
            {5.02,412,440,0},{5.3,412,440,0},{6.1,520,316,.18},{6.3,520,316,0},{7.4,402,300,-.12},{7.6,402,300,0},{8.2,486,262,-.15},
            {8.5,486,262,0},{8.75,506,250,0},{9.0,474,256,0},{9.3,490,254,0},{9.6,490,254,0}};
        s->win[0] = (Win){250,236,460,330,1}; s->win[1] = (Win){36,172,290,320,1}; s->win[2] = (Win){742,150,310,340,1};
        s->pointer = along(path, 18, s->t);
        if (at(s, 0)) place(s, 1, 610, STANDING, -1);
        s->blank = s->t < 4.35;
        if (at(s, 4.35)) { s->life->mode = FALLING; s->life->since = s->now; s->life->x = 610; s->life->y = 626; s->life->fell_from = 626; }
        if (at(s, 6.05)) walkTo(s, 410, TO_REST, 1.15);
        if (at(s, 7.9)) comfort(s, SITTING);
    });
    // 2. Morning. Maple has somewhere to be.
    if (want("run")) shoot(@"run", 4.8, 104, 1, ^(Scene *s) {
        static const Key path[] = {{0,196,440,0},{.5,196,440,0},{1.9,520,410,-.2},{2.3,520,410,0},{3.6,640,262,.2},{4.8,664,226,0}};
        s->win[0] = (Win){690,150,330,480,1}; s->win[1] = (Win){-70,340,350,300,1}; s->win[2] = (Win){370,300,360,320,1};
        s->pointer = along(path, 6, s->t);
        if (at(s, 0)) { place(s, 2, 10, STANDING, 1); walkTo(s, 250, TO_LEAP, 2.6); s->life->target = 3; s->life->aim = 100; s->life->stride = .8; }
        if (s->life->mode == RESTING && s->life->on == 3 && s->now - s->life->since > .06) {
            walkTo(s, 690 - .32*s->size, TO_CLIMB, 2.6); s->life->target = 1; s->life->edge = -1;
        }
    });
    // 3. Noon. A window goes for a ride, and so does Pip.
    if (want("ride")) shoot(@"ride", 2.4, 104, 0, ^(Scene *s) {
        static const Key slide[] = {{0,170,290,0},{.3,170,290,0},{1.2,470,250,-.16},{1.36,470,250,0},{2.3,215,274,-.12},{2.4,215,274,0}};
        CGPoint w = along(slide, 6, s->t);
        s->win[0] = (Win){w.x,w.y,350,240,1}; s->win[1] = (Win){724,196,350,330,1}; s->win[2] = (Win){-88,150,300,300,1};
        double in = jerk((s->t + .2) / .42), out = 0;
        s->pointer = CGPointMake(w.x + 230 + 150*(1-in) - 30*out, w.y + 16 + 120*(1-in) + 60*out);
        s->press = smooth(.2,.28,s->t);
        if (at(s, 0)) place(s, 1, 280, SITTING, 1);
    });
    // 4. Late afternoon. An honest mistake.
    if (want("oops")) shoot(@"oops", 4.8, 84, 1, ^(Scene *s) {
        static const Key path[] = {{0,690,350,0},{.25,690,350,0},{1.15,388,158,.16},{1.7,388,158,0},{1.85,381,150,0},{2.5,381,150,0},{2.62,374,168,0},{3.1,374,168,0},{4.2,416,420,.16},{4.8,420,414,0}};
        s->win[0] = (Win){360,130,270,210,1 - smooth(2.40,2.50,s->t)}; s->win[1] = (Win){80,480,800,240,1};
        s->pointer = along(path, 10, s->t);
        s->press = click(2.4, s->t);
        if (at(s, 0)) place(s, 1, 520, SITTING, -1);
    });
    // 5. Dusk. Somebody is watching.
    if (want("peek")) shoot(@"peek", 4.8, 116, 2, ^(Scene *s) {
        static const Key path[] = {{0,640,190,0},{.2,640,190,0},{1.0,700,226,.1},{1.75,700,226,0},{2.6,566,250,-.2},{3.4,566,250,0},{4.0,552,240,0},{4.8,552,240,0}};
        s->win[0] = (Win){190,310,580,300,1}; s->win[1] = (Win){90,130,260,260,1};
        s->pointer = along(path, 8, s->t);
        if (at(s, 0)) place(s, 1, 450, STANDING, 1);
        dudes_Life *l = s->life;
        if (s->t < 0.55) { l->mode = PEEKING; l->from_x = l->goal = 450 - 190; l->since = s->now - 1.25; }
        if (at(s, 3.85)) walkTo(s, 492, TO_REST, .8); // well, hello
    });
    // 6. Late again, but not alone.
    if (want("nap")) shoot(@"nap", 4.8, 112, 0, ^(Scene *s) {
        static const Key path[] = {{0,560,440,0},{1.7,560,440,0},{3.0,642,300,.14},{4.8,642,300,0}};
        s->win[0] = (Win){220,268,520,330,1}; s->win[1] = (Win){772,196,280,330,1}; s->win[2] = (Win){20,176,270,330,1};
        s->pointer = along(path, 4, s->t);
        if (at(s, 0)) place(s, 1, 600, NAPPING, -1);
    });
    // In between: things to do together. Follow Pointer mode, driven by a hand.
    // Small jobs, each one ticked off with a paw.
    if (want("tap")) shoot(@"tap", 4.8, 112, 2, ^(Scene *s) {
        static const Key path[] = {{0,720,430,0},{.05,720,430,0},{.55,601,201,.14},{1.32,601,201,0},{1.66,601,253,0},{1.92,601,253,0},{2.26,601,305,0},{2.52,601,305,0},{3.3,601,357,.1},{4.3,601,357,0},{4.75,612,344,0},{4.8,612,344,0}};
        s->follow = true;
        s->win[0] = (Win){210,130,430,330,1};
        s->pointer = along(path, 12, s->t);
        const double hits[] = {1.2, 1.8, 2.4, 3.6};
        for (int i = 0; i < 4; i++) { s->press = fmax(s->press, click(hits[i], s->t)); if (at(s, hits[i])) s->clicked = true; }
    });
    // A long page, and somebody who loves long pages.
    if (want("roll")) shoot(@"roll", 4.8, 112, 0, ^(Scene *s) {
        static const Key path[] = {{0,800,400,0},{.02,800,400,0},{.36,560,330,-.1},{.6,560,330,0},{.9,566,322,0},{1.8,566,322,0},{2.2,560,328,0},{4.8,560,328,0}};
        s->follow = true;
        s->win[0] = (Win){170,70,430,520,1};
        s->pointer = along(path, 8, s->t);
        const double flick[][3] = {{.6,.9,430},{1.8,.9,560},{3.0,1.5,1150}};
        s->extra = 0;
        for (int i = 0; i < 3; i++) {
            double u = fmin(1, fmax(0, (s->t - flick[i][0]) / flick[i][1]));
            s->extra += flick[i][2] * (1 - pow(1 - u, 3));
            if (u > 0 && u < .62) s->scrolled = true;
        }
    });
    // Nobody waits well for an installer.
    if (want("shake")) shoot(@"shake", 4.8, 112, 0, ^(Scene *s) {
        static const Key path[] = {{0,350,452,0},{.25,350,452,0},{.65,400,436,0},{2.05,410,436,0},{4.8,410,436,0}};
        s->follow = true;
        s->win[0] = (Win){270,116,420,170,1};
        s->pointer = along(path, 5, s->t);
        s->pointer.x += 112 * sin((s->t - .75) * 2 * M_PI * 3.3) * smooth(.75, 1.0, s->t) * (1 - smooth(1.75, 2.05, s->t));
    });
    // Hands on the keys: she's behind the window before the third letter lands. She peeks, comes up
    // for a better look when the typing stops, ducks when it starts again and leans out round the side. Touch the pointer and she's back.
    if (want("type")) shoot(@"type", 9.6, 112, 1, ^(Scene *s) {
        static const Key path[] = {{0,430,478,0},{.1,430,478,0},{.6,452,466,0},{7.75,452,466,0},{8.2,400,452,.15},{9.6,400,452,0}};
        // She has been at the top long enough. When the typing starts again, the engine finds her a new spot.
        if (at(s, 3.9)) s->state->since -= 3;
        s->follow = true;
        s->win[0] = (Win){190,230,560,420,1};
        s->pointer = along(path, 6, s->t);
        for (int i = 0; i < 24; i++) if (at(s, .85 + i * .06) || (i < 19 && at(s, 4.0 + i * .06))) s->typed = true;
    });
    // Choosing a housemate, with the menu bar's own menu.
    if (want("menu")) shoot(@"menu", 4.8, 124, 0, ^(Scene *s) {
        static const Key path[] = {{0,600,250,0},{.1,600,250,0},{.52,800,15,-.1},{.8,800,15,0},{1.1,874,73,0},{1.3,874,73,0},{1.55,876,98,0},{1.75,876,98,0},{2.0,874,123,0},{2.55,874,123,0},{3.4,520,250,.15},{4.8,520,250,0}};
        s->win[0] = (Win){110,330,480,300,1};
        s->pointer = along(path, 12, s->t);
        s->press = fmax(click(.6, s->t), click(2.4, s->t));
        s->extra = s->t < 1.0 || s->t > 2.45 ? 0 : s->pointer.y < 86 ? 1 : s->pointer.y < 111 ? 2 : 3;
        if (at(s, 0)) place(s, 1, 330, SITTING, 1);
        if (s->t >= 2.45) s->pet = 2;
        if (at(s, 2.45)) { comfort(s, STANDING); s->life->sit = 0; s->life->landed = s->now; } // a bounce hello
        if (at(s, 2.95)) walkTo(s, 420, TO_REST, .9);
    });
    // 7. Home.
    for (unsigned pet = 0; pet < 3; pet++) {
        const char *names[] = {"home_0", "home_1", "home_2"};
        if (want("home")) shoot(@(names[pet]), 7.2, 108, pet, ^(Scene *s) {
            static const Key path[] = {{0,1010,470,0},{3.7,1010,470,0},{4.9,560,226,.16},{7.2,560,226,0}};
            s->win[0] = (Win){140,250,680,214,1};
            s->pointer = along(path, 4, s->t);
            dudes_Life *l = s->life;
            if (at(s, 0)) place(s, 1, pet == 0 ? 262 : pet == 1 ? 690 : 476, STANDING, pet == 1 ? -1 : 1);
            if (pet == 0) {
                if (at(s, 0)) { l->mode = FALLING; l->y = 640; l->fell_from = 640; }
                if (at(s, 1.5)) comfort(s, SITTING);
            } else if (pet == 1) {
                if (at(s, 0)) { l->mode = CLIMBING; l->since = s->now - 1; l->target = 1; l->edge = 1; l->along = -150; l->facing = -1; }
                if (at(s, 1.95)) walkTo(s, 690, TO_REST, 1.5);
                if (at(s, 5.4)) comfort(s, NAPPING);
            } else {
                double phase = s->t < 2.4 ? fmin(1.2, .9 + s->t) : fmin(3.8, 1.2 + s->t - 2.4);
                l->mode = PEEKING; l->from_x = l->goal = 476 - 140; l->since = s->now - phase;
            }
        });
    }
    return 0;
}}

// ---------------------------------------------------------------- still art
static void png(NSString *name, CGSize size, double scale, void (^draw)(CGContextRef)) {
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    size_t w = size.width * scale, h = size.height * scale;
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    CGContextTranslateCTM(ctx, 0, h);
    CGContextScaleCTM(ctx, scale, -scale);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    draw(ctx);
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[gOut stringByAppendingFormat:@"/%@.png", name] atomically:YES];
    CGImageRelease(image); CGContextRelease(ctx);
}

static NSColor *hex(unsigned c) {
    return [NSColor colorWithSRGBRed:(c >> 16)/255. green:(c >> 8 & 255)/255. blue:(c & 255)/255. alpha:1];
}
static void gradient(CGContextRef ctx, unsigned top, unsigned bottom, double y0, double y1) {
    NSArray *colors = @[(id)hex(top).CGColor, (id)hex(bottom).CGColor];
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGGradientRef g = CGGradientCreateWithColors(rgb, (__bridge CFArrayRef)colors, NULL);
    CGContextDrawLinearGradient(ctx, g, CGPointMake(0, y0), CGPointMake(0, y1), kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(g); CGColorSpaceRelease(rgb);
}

// One landscape under many skies.
typedef struct { NSString *name; unsigned sky0, sky1, sun; double sunX, sunY, sunR; unsigned hills[4][2]; bool stars; } Sky;

static void landscape(Sky s) {
    png(s.name, CGSizeMake(960, 540), 3, ^(CGContextRef ctx) {
        gradient(ctx, s.sky0, s.sky1, 0, 430);
        srand48(41);
        for (int i = 0; s.stars && i < 90; i++) {
            double x = drand48()*960, y = pow(drand48(), 1.4)*330, r = 0.35 + pow(drand48(), 4)*1.1;
            CGContextSetRGBFillColor(ctx, 1, .96, .86, .25 + .6*drand48());
            CGContextFillEllipseInRect(ctx, CGRectMake(x-r, y-r, 2*r, 2*r));
        }
        for (int i = 3; i >= 0; i--) {
            double r = s.sunR * (1 + i*0.62);
            CGContextSetFillColorWithColor(ctx, [hex(s.sun) colorWithAlphaComponent:i ? 0.10 : 1].CGColor);
            CGContextFillEllipseInRect(ctx, CGRectMake(s.sunX-r, s.sunY-r, 2*r, 2*r));
        }
        const double level[] = {330, 372, 424, 478}, amp[] = {34, 28, 30, 20}, freq[] = {.0072, .0098, .0066, .0084}, phase[] = {.4, 2.2, 4.1, .9};
        for (int j = 0; j < 4; j++) {
            CGMutablePathRef hill = CGPathCreateMutable();
            CGPathMoveToPoint(hill, NULL, -5, 545);
            for (int x = -5; x <= 965; x += 5) {
                double y = level[j] - amp[j]*sin(x*freq[j]+phase[j]) - amp[j]*.32*sin(x*freq[j]*2.3+phase[j]*3);
                CGPathAddLineToPoint(hill, NULL, x, y);
            }
            CGPathAddLineToPoint(hill, NULL, 965, 545);
            CGPathCloseSubpath(hill);
            CGContextSaveGState(ctx);
            CGContextAddPath(ctx, hill); CGContextClip(ctx);
            gradient(ctx, s.hills[j][0], s.hills[j][1], level[j]-amp[j], level[j]+110);
            CGContextRestoreGState(ctx);
            CGPathRelease(hill);
        }
    });
}

static NSFont *rounded(double pt, NSFontWeight weight) {
    NSFont *f = [NSFont systemFontOfSize:pt weight:weight];
    return [NSFont fontWithDescriptor:[f.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignRounded] size:pt];
}
static void text(NSString *s, double x, double y, NSFont *font, unsigned ink) {
    [s drawAtPoint:NSMakePoint(x, y) withAttributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: hex(ink)}];
}
static void rrect(double x, double y, double w, double h, double r, unsigned color) {
    [hex(color) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x, y, w, h) xRadius:r yRadius:r] fill];
}


// ---------------------------------------------------------------- the desktop's own pictures
enum { CREAM = 0xFFF5DC, INK = 0x211D31, STAR = 0xFFD35C, MUTE = 0x8A839B };
typedef struct { const char *words; double pt; unsigned ink; } Line;

// Each headline is a PNG with its baseline 1.1 em down and 0.25 em of room on the left. lines.trk has
// point size, advance, width, height and word count, then a row per word with the edges to cut it at.
static void headlines(void) {
    const Line all[] = {
        {"You’re here all day.", 50, CREAM}, {"What if somebody lived here?", 50, CREAM}, {"High five.", 54, INK}, {"Wheee!", 64, INK},
        {"Sorry, Maple.", 50, INK}, {"Sorry, Pip.", 50, INK}, {"Busy? They’ll wait.", 50, CREAM},
        {"Just somebody home.", 46, STAR}, {"Who’s moving in?", 50, INK},
        {"DesktopDudes", 86, INK}, {"Somebody lives here now.", 33, 0xC93A33}, {"Adopt one on GitHub", 32, CREAM},
    };
    NSMutableString *rows = [NSMutableString string];
    for (size_t i = 0; i < sizeof all / sizeof *all; i++) {
        NSString *s = @(all[i].words);
        double pt = all[i].pt, pad = ceil(pt * 0.25);
        NSFont *font = rounded(pt, NSFontWeightHeavy);
        NSDictionary *look = @{NSFontAttributeName: font, NSKernAttributeName: @(-0.012 * pt)};
        double advance = [s sizeWithAttributes:look].width;
        CGSize size = CGSizeMake(ceil(advance + 2 * pad), ceil(pt * 1.5));
        unsigned ink = all[i].ink;
        png([NSString stringWithFormat:@"line_%zu", i], size, 3, ^(CGContextRef ctx) {
            (void)ctx;
            NSMutableDictionary *d = look.mutableCopy;
            d[NSForegroundColorAttributeName] = hex(ink);
            [s drawAtPoint:NSMakePoint(pad, round(1.1 * pt) - font.ascender) withAttributes:d];
        });
        NSArray<NSString *> *words = [s componentsSeparatedByString:@" "];
        [rows appendFormat:@"%g %.3f %g %g %lu\n", pt, advance, size.width, size.height, words.count];
        double left = 0;
        NSString *before = @"";
        for (NSUInteger w = 0; w < words.count; w++) {
            before = [before stringByAppendingString:words[w]];
            double a = [before sizeWithAttributes:look].width;
            before = [before stringByAppendingString:@" "];
            double b = [before sizeWithAttributes:look].width;
            double right = w + 1 == words.count ? size.width : pad + (a + b) / 2;
            [rows appendFormat:@"%.3f %.3f 0 0 0\n", left, right];
            left = right;
        }
    }
    [rows writeToFile:[gOut stringByAppendingPathComponent:@"lines.trk"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

typedef void (^Inside)(CGContextRef ctx, unsigned ink, unsigned soft, unsigned line);
static void window(NSString *name, double w, double h, NSString *title, bool dark, Inside inside) {
    png(name, CGSizeMake(w, h), 3, ^(CGContextRef ctx) {
        CGContextSaveGState(ctx);
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0, 0, w, h) xRadius:13 yRadius:13] addClip];
        rrect(0, 0, w, h, 0, dark ? 0x26233C : 0xFFFDF8);
        rrect(0, 0, w, 36, 0, dark ? 0x35314F : 0xF1ECE8);
        const unsigned dots[] = {0xFF5F57, 0xFEBC2E, 0x28C840};
        for (int i = 0; i < 3; i++) rrect(15 + i*19, 12.5, 11.5, 11.5, 5.75, dots[i]);
        NSFont *f = [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
        text(title, 80, 9.5, f, dark ? 0xD9D4EC : INK);
        inside(ctx, dark ? 0xEDE9FA : 0x2A2440, dark ? 0x9891B8 : MUTE, dark ? 0x3B3757 : 0xE9E3EA);
        CGContextRestoreGState(ctx);
    });
}
static NSFont *plain(double pt, NSFontWeight w) { return [NSFont systemFontOfSize:pt weight:w]; }

static void hillsIn(CGContextRef ctx, NSRect r, unsigned sky, unsigned hill, double phase) {
    CGContextSaveGState(ctx);
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:10 yRadius:10] addClip];
    rrect(r.origin.x, r.origin.y, r.size.width, r.size.height, 0, sky);
    [[hex(0xFFFFFF) colorWithAlphaComponent:.8] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(r.origin.x + r.size.width*(.2+.5*phase), r.origin.y + r.size.height*.16, r.size.height*.22, r.size.height*.22)] fill];
    for (int j = 0; j < 3; j++) {
        [[hex(hill) colorWithAlphaComponent:.42 + .28*j] setFill];
        double cx = r.origin.x + r.size.width * fmod(phase + .37*j + .15, 1), rad = r.size.width * (.62 - .07*j);
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(cx-rad, r.origin.y + r.size.height*(.5 + .14*j), rad*2, rad*1.5)] fill];
    }
    CGContextRestoreGState(ctx);
}

static void inbox(NSString *name, double w, double h, bool dark) {
    window(name, w, h, @"Inbox (1,204)", dark, ^(CGContextRef c, unsigned ink, unsigned soft, unsigned line) {
        (void)c;
        NSArray *who = @[@"Dana", @"Facilities", @"Dana", @"Calendar", @"Dana", @"Noreply"];
        NSArray *what = @[@"Following up on my follow-up", @"The good stapler is missing", @"Quick question (long)", @"Meeting about the meeting", @"Did you see my follow-up?", @"You have 1,203 other emails"];
        for (int i = 0; i < 6; i++) {
            double y = 48 + i*50;
            rrect(20, y+9, 9, 9, 4.5, 0x4E8DF5);
            text(who[i], 40, y, plain(15, NSFontWeightBold), ink);
            text(what[i], 40, y+20, plain(14, NSFontWeightRegular), soft);
            rrect(40, y+45, w-60, 1, 0, line);
        }
    });
}
static void calendar(NSString *name, double w, double h, bool dark) {
    window(name, w, h, @"This week", dark, ^(CGContextRef c, unsigned ink, unsigned soft, unsigned line) {
        (void)c; (void)ink;
        const unsigned tint[] = {0xE5636F, 0x4E8DF5, 0x9A7BEA, 0xE99A3C, 0x3CA892};
        double col = (w-40)/5;
        for (int d = 0; d < 5; d++) {
            text(@[@"M",@"T",@"W",@"T",@"F"][d], 20 + d*col + col/2 - 5, 46, plain(13, NSFontWeightBold), soft);
            rrect(20 + d*col, 68, 1, h, 0, line);
            for (int k = 0; k < 5; k++) if ((d*3 + k*5) % 4 != 1) rrect(23 + d*col, 72 + k*56 + (d%2)*12, col-5, 34 + ((d+k)%3)*9, 5, tint[(d*2+k)%5]);
        }
    });
}
static void sheet(NSString *name, double w, double h, bool dark) {
    window(name, w, h, @"Budget v9 FINAL (2)", dark, ^(CGContextRef c, unsigned ink, unsigned soft, unsigned line) {
        (void)c; (void)ink;
        for (int r = 0; r < 13; r++) {
            rrect(0, 44 + r*25, w, 1, 0, line);
            for (int k = 0; k < 4; k++) text([NSString stringWithFormat:@"%d,%03d", 1+(r*7+k*5)%9, (r*317+k*431)%1000], 18 + k*(w-20)/4, 48 + r*25, [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular], (r*k)%7 == 5 ? 0xE5636F : soft);
        }
        for (int k = 1; k < 4; k++) rrect(8 + k*(w-20)/4, 44, 1, h, 0, line);
    });
}
static void picture(NSString *name, double w, double h, NSString *title, unsigned sky, unsigned hill, double phase) {
    window(name, w, h, title, false, ^(CGContextRef c, unsigned ink, unsigned soft, unsigned line) {
        (void)ink; (void)soft; (void)line;
        hillsIn(c, NSMakeRect(14, 50, w-28, h-64), sky, hill, phase);
    });
}
static void list(NSString *name, double w, double h, NSString *title, NSArray *rows) {
    window(name, w, h, title, false, ^(CGContextRef c, unsigned ink, unsigned soft, unsigned line) {
        (void)c; (void)soft;
        for (NSUInteger i = 0; i < rows.count; i++) {
            rrect(22, 56 + i*40, 18, 18, 9, line);
            if (i < 1) rrect(26, 60 + i*40, 10, 10, 5, 0xE5636F);
            text(rows[i], 52, 54 + i*40, plain(17, NSFontWeightMedium), ink);
        }
    });
}

static void bar(NSString *name, NSString *time, bool day) {
    png(name, CGSizeMake(960, 27), 4, ^(CGContextRef ctx) {
        unsigned ink = day ? INK : 0xFFFFFF;
        CGContextSetFillColorWithColor(ctx, day ? [NSColor colorWithWhite:1 alpha:.3].CGColor : [hex(0x0C081E) colorWithAlphaComponent:.36].CGColor);
        CGContextFillRect(ctx, CGRectMake(0, 0, 960, 27));
        text(@"Finder", 22, 5, plain(13, NSFontWeightBold), ink);
        text(@"File", 80, 5, plain(13, NSFontWeightMedium), ink);
        text(@"Edit", 116, 5, plain(13, NSFontWeightMedium), ink);
        text(@"View", 154, 5, plain(13, NSFontWeightMedium), ink);
        NSImage *paw = [[NSImage imageWithSystemSymbolName:@"pawprint.fill" accessibilityDescription:nil]
            imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightSemibold]];
        paw = [paw imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[hex(ink)]]];
        [paw drawInRect:NSMakeRect(800 - paw.size.width/2, 13.5 - paw.size.height/2, paw.size.width, paw.size.height)
               fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        double w = [time sizeWithAttributes:@{NSFontAttributeName: plain(13, NSFontWeightMedium)}].width;
        text(time, 940 - w, 5, plain(13, NSFontWeightMedium), ink);
    });
}

static void art(void) {
    headlines();
    landscape((Sky){@"night", 0x0F1030, 0x3A2F66, 0xFFF1CF, 552, 66, 20, {{0x3B346F,0x2C2759},{0x2D2858,0x211D45},{0x211D45,0x181534},{0x171431,0x100E24}}, true});
    landscape((Sky){@"morning", 0xFFC9A3, 0xFFE9C9, 0xFFF6E0, 420, 150, 44, {{0xF7A98B,0xEE8F7B},{0xE98A7C,0xD9717A},{0xC9667A,0xAE5474},{0x9C4C70,0x7E3D66}}, false});
    landscape((Sky){@"noon", 0x6FD3E6, 0xD4F4EC, 0xFFFBE8, 450, 92, 36, {{0x8CDCC2,0x6CCBB0},{0x5CC2A6,0x43AE98},{0x37A08F,0x278A80},{0x217C76,0x166463}}, false});
    landscape((Sky){@"gold", 0xFFB347, 0xFFE09A, 0xFFF7D6, 760, 210, 54, {{0xF79A4B,0xF0823F},{0xE9763F,0xD95F3E},{0xC9533F,0xAF4141},{0x9A3A42,0x7C2C3C}}, false});
    landscape((Sky){@"dusk", 0x51408F, 0xF39AA0, 0xFFD9B0, 790, 210, 44, {{0xA2689F,0x855592},{0x744B89,0x5D3E7B},{0x4F366F,0x3E2B5E},{0x34254F,0x271C3F}}, false});
    landscape((Sky){@"mint", 0xF7E38F, 0xFBF6D2, 0xFFFDF0, 330, 96, 34, {{0xBFDc9A,0xA6CE8B},{0x93C283,0x79B27A},{0x66A377,0x4E8D6C},{0x3F7B62,0x2F6354}}, false});
    landscape((Sky){@"blue", 0x86B8FF, 0xDDEBFF, 0xFFFCEB, 742, 110, 38, {{0xB9B4F2,0xA39CE8},{0x958CE0,0x7F75D2},{0x6E64C2,0x594FAC},{0x4C4497,0x3B3480}}, false});
    landscape((Sky){@"rain", 0x9FB2C8, 0xDCE3E8, 0xF6F4EC, 640, 120, 30, {{0xBAC9D2,0xA8BAC6},{0xA3B6C3,0x90A6B5},{0x8AA0B1,0x768EA1},{0x5E758A,0x4A6076}}, false});
    landscape((Sky){@"evening", 0x17365C, 0xE78F7C, 0xFFD9A8, 250, 250, 40, {{0x7D6387,0x655279},{0x51476F,0x403A61},{0x353257,0x29284A},{0x201F3D,0x171730}}, true});
    landscape((Sky){@"dawn", 0xF6B9C9, 0xFFE3D3, 0xFFF8EA, 330, 210, 40, {{0xE8A3BC,0xD98CB0},{0xCB7FAC,0xB46C9F},{0x9C5C94,0x824C84},{0x6F4076,0x573263}}, false});
    // Darkens the top of a night so that type reads over the windows.
    png(@"shade", CGSizeMake(960, 190), 1, ^(CGContextRef ctx) {
        for (int y = 0; y < 190; y++) {
            CGContextSetFillColorWithColor(ctx, [hex(0x0F1030) colorWithAlphaComponent:0.92 * (1 - smooth(70, 190, y))].CGColor);
            CGContextFillRect(ctx, CGRectMake(0, y, 960, 1));
        }
    });
    png(@"caret", CGSizeMake(2, 30), 4, ^(CGContextRef ctx) {
        CGContextSetFillColorWithColor(ctx, hex(0xFFD35C).CGColor);
        CGContextFillRect(ctx, CGRectMake(0, 0, 2, 30));
    });
    // Windows, named scene_index to match the tracks.
    inbox(@"win_0_0", 460, 330, true); calendar(@"win_0_1", 290, 320, true); sheet(@"win_0_2", 310, 340, true);
    list(@"win_1_0", 330, 480, @"Today", @[@"Coffee", @"Water the plants", @"Call the dentist", @"Find the other sock", @"Close some tabs", @"Go outside"]);
    picture(@"win_1_1", 350, 300, @"Photos", 0xBFE3F5, 0x3C8FB8, .3); inbox(@"win_1_2", 360, 320, false);
    picture(@"win_4_0", 350, 240, @"Trip ideas", 0xFFD9A0, 0xE9763F, .55); sheet(@"win_4_1", 350, 330, false); calendar(@"win_4_2", 300, 300, false);
    list(@"win_5_0", 270, 210, @"Untitled", @[@"Close this", @"That’s all"]); picture(@"win_5_1", 800, 240, @"Somewhere nice", 0xF9C6CF, 0xC9667A, .7);
    picture(@"win_7_0", 580, 300, @"Nothing to see here", 0xD6CCFA, 0x7A62C9, .15); calendar(@"win_7_1", 260, 260, false);
    window(@"win_9_0", 520, 330, @"Chapter One", true, ^(CGContextRef c, unsigned ink, unsigned soft, unsigned line) { (void)c; (void)ink; (void)soft; (void)line; });
    sheet(@"win_9_1", 280, 330, true); calendar(@"win_9_2", 270, 330, true);
    window(@"win_11_0", 680, 214, @"Home", false, ^(CGContextRef c, unsigned ink, unsigned soft, unsigned line) { (void)c; (void)ink; (void)soft; (void)line; });
    // Jobs, with their boxes on the right, where a pet has room beside the pointer.
    window(@"win_2_0", 430, 330, @"Today", false, ^(CGContextRef c, unsigned ink, unsigned soft, unsigned line) {
        (void)c; (void)soft;
        NSArray *jobs = @[@"Water the plants", @"Call the dentist", @"Find the other sock", @"Go outside"];
        for (int i = 0; i < 4; i++) {
            text(jobs[i], 28, 57 + i*52, plain(22, NSFontWeightMedium), ink);
            [hex(0xCFC6D2) setStroke];
            NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(378, 58 + i*52, 26, 26)];
            ring.lineWidth = 2; [ring stroke];
            rrect(28, 96 + i*52, 374, 1, 0, line);
        }
    });
    png(@"tick", CGSizeMake(32, 32), 6, ^(CGContextRef ctx) {
        (void)ctx;
        rrect(1, 1, 30, 30, 15, 0xE5636F);
        NSBezierPath *p = [NSBezierPath bezierPath];
        [p moveToPoint:NSMakePoint(9.5, 16.5)]; [p lineToPoint:NSMakePoint(14, 21)]; [p lineToPoint:NSMakePoint(22.5, 11.5)];
        p.lineWidth = 3.4; p.lineCapStyle = NSLineCapStyleRound; p.lineJoinStyle = NSLineJoinStyleRound;
        [NSColor.whiteColor setStroke]; [p stroke];
    });
    Inside empty = ^(CGContextRef c, unsigned ink, unsigned soft, unsigned line) { (void)c; (void)ink; (void)soft; (void)line; };
    window(@"win_3_0", 430, 520, @"Places to go someday", false, empty);
    // The page inside it, scrolled by the film.
    png(@"feed", CGSizeMake(430, 2640), 2, ^(CGContextRef ctx) {
        const struct { unsigned sky, hill; double phase; const char *name; } cards[] = {
            {0xFFD9A0,0xE9763F,.55,"The desert, probably"}, {0xBFE3F5,0x3C8FB8,.3,"A lake with no signal"}, {0xF9C6CF,0xC9667A,.7,"Wherever this is"},
            {0xD8F0C8,0x4E9A6C,.1,"Hills. So many hills"}, {0xD6CCFA,0x7A62C9,.85,"The moon (pending)"}, {0xFFE9A8,0xD9902F,.42,"Dana’s cabin"},
            {0xC4EFE6,0x2F9C8C,.62,"Somewhere with otters"}, {0xFFC9B0,0xC9503F,.2,"A volcano, from afar"}, {0xCFE0FF,0x5566C4,.75,"Home, by the long way"}, {0xF6D3EC,0xA2559A,.35,"Bed"}};
        for (int i = 0; i < 10; i++) {
            hillsIn(ctx, NSMakeRect(20, 14 + i*262, 390, 206), cards[i].sky, cards[i].hill, cards[i].phase);
            text(@(cards[i].name), 22, 226 + i*262, plain(18, NSFontWeightSemibold), 0x2A2440);
        }
    });
    window(@"win_6_0", 420, 170, @"Installing", false, ^(CGContextRef c, unsigned ink, unsigned soft, unsigned line) {
        (void)c;
        text(@"Almost done…", 28, 54, plain(24, NSFontWeightSemibold), ink);
        rrect(28, 98, 364, 12, 6, line);
        rrect(28, 98, 358, 12, 6, 0x4E8DF5);
        text(@"99%. About 3 hours left", 28, 122, plain(16, NSFontWeightRegular), soft);
    });
    window(@"win_8_0", 560, 420, @"Quarterly report (take six)", true, empty);
    picture(@"win_10_0", 480, 300, @"Spare room", 0xFFE3C2, 0xD98CB0, .62);
    // The app's menu, as macOS draws it, and its three pet rows lit up.
    {
        static const char *const rows[] = {"Pip the Cat","Maple the Fox","Mochi the Bunny",0,"Explore Windows","Follow Pointer",0,"Size","Classic Artwork","Hide While Typing","Show in Full Screen","Reduce Motion",0,"Pause","Quit DesktopDudes"};
        void (^row)(int, double, bool) = ^(int i, double y, bool lit) {
            unsigned ink = lit ? 0xFFFFFF : INK;
            if (i == 0 || i == 4 || i == 9) text(@"✓", 11, y+3, plain(13, NSFontWeightBold), ink);
            double x = 28;
            if (i < 3) { DrawDude(NSGraphicsContext.currentContext.CGContext, CGPointMake(40, y+12), 23, i, (dudes_Pose){.side = 1}); x = 58; }
            text(@(rows[i]), x, y+4, plain(13.5, NSFontWeightMedium), ink);
            if (i == 7) text(@"›", 214, y+1, plain(16, NSFontWeightMedium), ink);
            if (i == 14) text(@"⌘Q", 200, y+4, plain(13, NSFontWeightRegular), 0x9A92A6);
        };
        png(@"menu", CGSizeMake(236, 372), 4, ^(CGContextRef ctx) {
            (void)ctx;
            rrect(0, 0, 236, 372, 12, 0xFBF8FC);
            text(@"DesktopDudes", 14, 9, plain(11.5, NSFontWeightBold), MUTE);
            double y = 31;
            for (int i = 0; i < 15; i++) {
                if (!rows[i]) { rrect(14, y+5, 208, 1, 0, 0xDED8E4); y += 11; continue; }
                row(i, y, false); y += 25;
            }
        });
        for (int i = 0; i < 3; i++) png([NSString stringWithFormat:@"menu_%d", i], CGSizeMake(226, 25), 4, ^(CGContextRef ctx) {
            rrect(0, 0, 226, 25, 7, 0x3E7BF0);
            CGContextTranslateCTM(ctx, -5, 0);
            row(i, 0, true);
        });
    }
    // Drafts, typed on by the film: two late lines, then two dull ones.
    NSArray *draft = @[@"It was late, but the house", @"wasn’t quiet anymore.", @"Per my last six reports,", @"nothing is on fire."];
    NSMutableString *rows = [NSMutableString string];
    for (int i = 0; i < 4; i++) {
        NSString *s = draft[i];
        NSFont *f = [NSFont fontWithDescriptor:[plain(27, NSFontWeightRegular).fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignSerif] size:27];
        double w = [s sizeWithAttributes:@{NSFontAttributeName: f}].width;
        png([NSString stringWithFormat:@"draft_%d", i], CGSizeMake(ceil(w)+2, 40), 4, ^(CGContextRef ctx) { (void)ctx; text(s, 0, 2, f, 0xEDE9FA); });
        [rows appendFormat:@"%g 40 0 0 %lu\n", ceil(w)+2, s.length];
        for (NSUInteger k = 0; k <= s.length; k++) [rows appendFormat:@"%.3f 0 0 0 0\n", [[s substringToIndex:k] sizeWithAttributes:@{NSFontAttributeName: f}].width];
    }
    [rows writeToFile:[gOut stringByAppendingPathComponent:@"draft.trk"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSArray *times = @[@"11:48 PM", @"8:02 AM", @"9:30 AM", @"11:10 AM", @"12:15 PM", @"3:40 PM", @"4:55 PM", @"7:20 PM", @"8:35 PM", @"11:48 PM", @"7:45 AM", @"8:02 AM"];
    for (int i = 0; i < 12; i++) bar([NSString stringWithFormat:@"bar_%d", i], times[i], i != 0 && (i < 7 || i > 9));

    // The pointer, hotspot at (8, 8) in a 48 x 60 cell.
    png(@"pointer", CGSizeMake(48, 60), 8, ^(CGContextRef ctx) {
        const CGPoint p[] = {{8,8},{8,41.5},{15.8,34.2},{20.7,45.8},{26.4,43.4},{21.6,32},{32,31.4}};
        CGMutablePathRef path = CGPathCreateMutable();
        CGPathAddLines(path, NULL, p, 7);
        CGPathCloseSubpath(path);
        CGContextSetLineJoin(ctx, kCGLineJoinRound);
        CGContextSaveGState(ctx);
        CGContextSetShadowWithColor(ctx, CGSizeMake(0, -14), 22, [NSColor colorWithWhite:0 alpha:.42].CGColor);
        CGContextAddPath(ctx, path);
        CGContextSetLineWidth(ctx, 5.6);
        CGContextSetRGBStrokeColor(ctx, 1, 1, 1, 1);
        CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
        CGContextDrawPath(ctx, kCGPathFillStroke);
        CGContextRestoreGState(ctx);
        CGContextAddPath(ctx, path);
        CGContextSetLineWidth(ctx, 1.2);
        CGContextSetRGBStrokeColor(ctx, .07, .06, .1, 1);
        CGContextSetRGBFillColor(ctx, .07, .06, .1, 1);
        CGContextDrawPath(ctx, kCGPathFillStroke);
        CGPathRelease(path);
    });

    printf("art\n");
}
