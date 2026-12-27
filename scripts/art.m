// Offscreen rendering for the app icon and the character contact sheet.
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import "Render.h"

static void Icon(CGContextRef ctx) {
    CGPathRef tile = CGPathCreateWithRoundedRect(CGRectMake(94, 94, 836, 836), 186, 186, NULL);
    CGContextAddPath(ctx, tile);
    CGContextClip(ctx);
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    const CGFloat colors[] = {1, .81, .37, 1, 1, .38, .23, 1};
    CGGradientRef gradient = CGGradientCreateWithColorComponents(rgb, colors, NULL, 2);
    CGContextDrawLinearGradient(ctx, gradient, CGPointMake(512, 94), CGPointMake(512, 930), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(rgb);
    CGPathRelease(tile);
    if (!DrawDude(ctx, CGPointMake(524, 595), 875, 0, (dudes_Pose){.side=1, .reach=0.32})) exit(1);
}

static void Sheet(CGContextRef ctx) {
    dudes_Pose poses[] = {
        {.side=1}, {.side=1, .reach=1}, {.side=1, .spin=2.4},
        {.side=1, .dizzy=0.5, .time=0.5}, {.side=-1, .sleep=1}
    };
    for (unsigned pet = 0; pet < 3; pet++) {
        for (unsigned i = 0; i < 5; i++) {
            if ((i + pet) % 2) CGContextSetRGBFillColor(ctx, .13, .16, .25, 1);
            else CGContextSetRGBFillColor(ctx, .96, .92, .84, 1);
            CGContextFillRect(ctx, CGRectMake(i*200, pet*200, 200, 200));
            if (!DrawDude(ctx, CGPointMake(i*200+100, pet*200+100), 138, pet, poses[i])) exit(1);
        }
    }
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 3) return 2;
        bool icon = strcmp(argv[1], "icon") == 0;
        size_t width = icon ? 1024 : 1000, height = icon ? 1024 : 600;
        CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef ctx = CGBitmapContextCreate(NULL, width, height, 8, 0, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(rgb);
        if (!ctx) return 1;
        CGContextTranslateCTM(ctx, 0, height);
        CGContextScaleCTM(ctx, 1, -1);
        if (icon) Icon(ctx);
        else Sheet(ctx);
        CGImageRef image = CGBitmapContextCreateImage(ctx);
        NSURL *url = [NSURL fileURLWithPath:@(argv[2])];
        CGImageDestinationRef dst = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, NULL);
        if (!dst) return 1;
        CGImageDestinationAddImage(dst, image, NULL);
        bool written = CGImageDestinationFinalize(dst);
        CFRelease(dst);
        CGImageRelease(image);
        CGContextRelease(ctx);
        return written ? 0 : 1;
    }
}
