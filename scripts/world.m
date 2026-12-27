// Render the pet exploring a mock desktop, using the same engine and artwork as the app.
// world OUT.mp4 SECONDS PET SEED [STILLS_DIR EVERY]
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import "Render.h"
#include <assert.h>

enum { W = 1280, H = 800, FPS = 60, MAX = 8 };
static const unsigned dock = 0xFFFFFFFF;
typedef struct { dudes_Ledge box; unsigned color; bool open; double shown; } Window;

static double ease(double t) { t = fmin(1, fmax(0, t)); return t*t*(3-2*t); }

static void fill(CGContextRef c, unsigned rgb, double a) {
    CGContextSetRGBFillColor(c, (rgb>>16)/255., (rgb>>8&255)/255., (rgb&255)/255., a);
}
static void panel(CGContextRef c, CGRect r, double radius) {
    CGPathRef p = CGPathCreateWithRoundedRect(r, radius, radius, NULL);
    CGContextAddPath(c, p);
    CGContextFillPath(c);
    CGPathRelease(p);
}

static void drawWindow(CGContextRef c, Window w) {
    CGRect r = CGRectMake(w.box.left, H-w.box.top, w.box.right-w.box.left, w.box.top-w.box.bottom);
    CGContextSaveGState(c);
    CGContextSetAlpha(c, w.shown);
    CGColorRef dark = CGColorCreateGenericGray(0, .35);
    CGContextSetShadowWithColor(c, CGSizeMake(0, -8), 22, dark);
    CGColorRelease(dark);
    fill(c, 0xFBFAF7, 1);
    panel(c, r, 11);
    CGContextSetShadowWithColor(c, CGSizeZero, 0, NULL);
    fill(c, w.color, 1);
    panel(c, CGRectMake(r.origin.x, r.origin.y, r.size.width, 30), 11);
    CGContextFillRect(c, CGRectMake(r.origin.x, r.origin.y+14, r.size.width, 16));
    unsigned lights[] = {0xFF5F57, 0xFEBC2E, 0x28C840};
    for (int i = 0; i < 3; i++) { fill(c, lights[i], 1); CGContextFillEllipseInRect(c, CGRectMake(r.origin.x+13+i*19, r.origin.y+9, 12, 12)); }
    for (int i = 0; 52+i*24 < r.size.height-16; i++) {
        fill(c, 0x40405A, i%4==0 ? .22 : .10);
        panel(c, CGRectMake(r.origin.x+20, r.origin.y+48+i*24, (r.size.width-40)*(.45+.5*fabs(sin(i*2.3+w.box.id))), 9), 4.5);
    }
    CGContextRestoreGState(c);
}

static void drawPointer(CGContextRef c, double x, double y) {
    const CGPoint arrow[] = {{0,0},{0,19},{4.5,15},{7.5,22},{10.5,20.7},{7.6,14},{13.5,14}};
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, x, H-y);
    CGContextAddLines(c, arrow, 7);
    CGContextClosePath(c);
    fill(c, 0x15121F, 1);
    CGContextSetRGBStrokeColor(c, 1, 1, 1, 1);
    CGContextSetLineWidth(c, 1.6);
    CGContextDrawPath(c, kCGPathFillStroke);
    CGContextRestoreGState(c);
}

static void savePNG(CGContextRef c, NSString *path) {
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(d, image, NULL);
    CGImageDestinationFinalize(d);
    CFRelease(d);
    CGImageRelease(image);
}

int main(int argc, const char **argv) { @autoreleasepool {
    if (argc != 5 && argc != 7) return 2;
    int frames = atof(argv[2])*FPS;
    unsigned pet = atoi(argv[3]);
    NSURL *url = [NSURL fileURLWithPath:@(argv[1])];
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeMPEG4 error:nil];
    writer.shouldOptimizeForNetworkUse = YES;
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey:AVVideoCodecTypeH264, AVVideoWidthKey:@(W), AVVideoHeightKey:@(H),
        AVVideoCompressionPropertiesKey:@{AVVideoAverageBitRateKey:@5000000}}];
    AVAssetWriterInputPixelBufferAdaptor *pool = [AVAssetWriterInputPixelBufferAdaptor
        assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:@{
        (id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey:@(W), (id)kCVPixelBufferHeightKey:@(H)}];
    [writer addInput:input];
    if (![writer startWriting]) { NSLog(@"%@", writer.error); return 1; }
    [writer startSessionAtSourceTime:kCMTimeZero];

    // Front to back.
    Window windows[] = {
        {.box={.id=dock, .left=390, .right=890, .top=70, .bottom=0}, .open=true, .shown=1},
        {.box={.id=1, .left=120, .right=520, .bottom=150, .top=430}, .color=0xFFD9A8, .open=true, .shown=1},
        {.box={.id=2, .left=640, .right=1010, .bottom=110, .top=350}, .color=0xBFE5DC, .open=true, .shown=1},
        {.box={.id=3, .left=420, .right=860, .bottom=260, .top=570}, .color=0xD8D2FB, .open=true, .shown=1},
        {.box={.id=4, .left=930, .right=1210, .bottom=330, .top=620}, .color=0xF9CBD6, .open=true, .shown=1},
    };
    int count = sizeof windows/sizeof *windows;
    dudes_Life life = {.seed=strtoull(argv[4], NULL, 10)};
    // The director drags, closes and shakes whichever window the pet has settled on.
    int act = 0, prop = -1;
    double cue = 0, startX = 0, startY = 0, px = 1100, py = 200;
    unsigned lastMode = 99, lastOn = 99;
    const char *names[] = {"rest","walk","startled","fall","crouch","leap","climb","mantle","peek"};
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    for (int i = 0; i < frames; i++) @autoreleasepool {
        double t = (double)i/FPS;
        double wantX = 1100+60*sin(t*.31), wantY = 220+70*sin(t*.23);
        if (prop < 0 && t-cue > 7 && life.mode == 0 && t-life.since > .5) {
            for (int j = 1; j < count; j++) if (windows[j].box.id == life.on) { prop = j; cue = t; startX = windows[j].box.left; startY = windows[j].box.top; }
        }
        if (prop > 0) {
            Window *w = &windows[prop];
            double u = t-cue, width = w->box.right-w->box.left, height = w->box.top-w->box.bottom, x = startX, y = startY;
            double way = startX+width/2 < W/2-1 ? 1 : -1;
            if (act%3 == 0) { x += way*170*ease((u-.8)/1.3); y -= 45*sin(M_PI*ease((u-.8)/1.3)); }
            if (act%3 == 1 && u > 1) w->open = false;
            if (act%3 == 2 && u > .8 && u < 1.7) x += 75*sin((u-.8)*8*M_PI);
            w->box.left = x; w->box.right = x+width; w->box.top = y; w->box.bottom = y-height;
            wantX = act%3 == 1 ? x+19 : x+width*.35; wantY = act%3 == 1 ? y-15 : y-14;
            if (u > (act%3 == 1 ? 5 : 2.4)) { w->open = true; prop = -1; cue = t; act++; }
        }
        double follow = prop > 0 && t-cue > .75 ? 1 : .11;
        px += (wantX-px)*follow; py += (wantY-py)*follow;
        dudes_Ledge ledges[MAX];
        int n = 0;
        for (int j = 0; j < count; j++) {
            windows[j].shown += (windows[j].open-windows[j].shown)*.25;
            if (windows[j].open) ledges[n++] = windows[j].box;
        }
        dudes_Sample sample = {.time=t+1, .x=px, .y=py, .right=W, .bottom=3, .top=H-26, .size=68};
        dudes_Pose pose = dude_explore(&life, &sample, ledges, n);
        if (blood_last_trap_code()) { NSLog(@"trap: %s", blood_last_trap_msg()); return 1; }
        if (life.mode != lastMode || life.on != lastOn) {
            printf("%6.2f %-8s on %d  %.0f,%.0f%s\n", t, names[life.mode], (int)life.on, pose.x, pose.y, life.comfort && !life.mode ? (life.comfort == 1 ? " sit" : " nap") : "");
            lastMode = life.mode; lastOn = life.on;
        }

        while (!input.readyForMoreMediaData) [NSThread sleepForTimeInterval:.001];
        CVPixelBufferRef buffer = NULL;
        CVPixelBufferPoolCreatePixelBuffer(NULL, pool.pixelBufferPool, &buffer);
        CVPixelBufferLockBaseAddress(buffer, 0);
        CGContextRef c = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(buffer), W, H, 8, CVPixelBufferGetBytesPerRow(buffer), rgb,
            (CGBitmapInfo)kCGImageAlphaPremultipliedFirst|(CGBitmapInfo)kCGBitmapByteOrder32Little);
        CGContextTranslateCTM(c, 0, H);
        CGContextScaleCTM(c, 1, -1);
        const CGFloat sky[] = {.17,.22,.42,1, .93,.60,.52,1};
        CGGradientRef g = CGGradientCreateWithColorComponents(rgb, sky, NULL, 2);
        CGContextDrawLinearGradient(c, g, CGPointZero, CGPointMake(0, H), 0);
        CGGradientRelease(g);
        fill(c, 0x15182B, .55);
        CGContextFillRect(c, CGRectMake(0, 0, W, 26));
        for (int j = count-1; j > 0; j--) if (windows[j].shown > .02) drawWindow(c, windows[j]);
        fill(c, 0xE9E6F2, .62);
        panel(c, CGRectMake(390, H-70, 500, 66), 20);
        unsigned icons[] = {0x3E8EF7,0xF7B23E,0x52C27A,0xEF6C7B,0x8B6CF0,0x38B6C9,0xF2894E,0x59607A};
        for (int j = 0; j < 8; j++) { fill(c, icons[j], 1); panel(c, CGRectMake(406+j*60, H-61, 48, 48), 12); }
        CGPoint center = CGPointMake(pose.x, H-pose.y);
        CGContextSaveGState(c);
        ClipDude(c, center, 68, pose);
        CGColorRef rim = CGColorCreateGenericGray(1, .88);
        CGContextSetShadowWithColor(c, CGSizeZero, 2.5, rim);
        CGColorRelease(rim);
        CGContextBeginTransparencyLayer(c, NULL);
        if (!DrawDude(c, center, 68, pet, pose)) return 1;
        CGContextEndTransparencyLayer(c);
        CGContextRestoreGState(c);
        drawPointer(c, px, py);
        if (argc == 7 && i%(int)fmax(1, atof(argv[6])*FPS) == 0) {
            savePNG(c, [NSString stringWithFormat:@"%s/%05d.png", argv[5], i]);
            fprintf(stderr, "still %.1f,%.0f,%.0f\n", t, pose.x, pose.y);
        }
        CGContextRelease(c);
        CVPixelBufferUnlockBaseAddress(buffer, 0);
        [pool appendPixelBuffer:buffer withPresentationTime:CMTimeMake(i, FPS)];
        CVPixelBufferRelease(buffer);
    }
    [input markAsFinished];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    if (writer.status != AVAssetWriterStatusCompleted) { NSLog(@"%@", writer.error); return 1; }
    return 0;
} }
