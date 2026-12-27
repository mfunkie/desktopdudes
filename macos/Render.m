#import "Render.h"
#include <stdio.h>

static void Paint(CGContextRef ctx, dudes_Command cmd) {
    if (cmd.fill) {
        CGContextClosePath(ctx);
        CGContextSetRGBFillColor(ctx, (cmd.fill >> 16) / 255., (cmd.fill >> 8 & 255) / 255.,
                                (cmd.fill & 255) / 255., 1);
    }
    if (cmd.stroke) {
        CGContextSetLineWidth(ctx, cmd.width);
        CGContextSetRGBStrokeColor(ctx, (cmd.stroke >> 16) / 255., (cmd.stroke >> 8 & 255) / 255.,
                                  (cmd.stroke & 255) / 255., 1);
    }
    CGContextDrawPath(ctx, cmd.fill ? (cmd.stroke ? kCGPathFillStroke : kCGPathFill) : kCGPathStroke);
}

static bool drawCommands(CGContextRef ctx, CGPoint center, CGFloat size, unsigned pet, dudes_Pose pose, bool accents) {
    dudes_Command list[256];
    uint64_t count = accents ? dude_accents(&pose, list, 256) : dude_draw(&pose, pet, list, 256);
    if (blood_last_trap_code()) {
        fprintf(stderr, "Drawing failed: %s\n", blood_last_trap_msg());
        return false;
    }
    if (!count && accents) return true;
    if (!count) {
        fprintf(stderr, "Drawing buffer too small\n");
        return false;
    }
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, center.x, center.y);
    CGContextScaleCTM(ctx, size / 100, size / 100);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextBeginPath(ctx);
    for (uint64_t i = 0; i < count; i++) {
        dudes_Command cmd = list[i];
        switch (cmd.op) {
            case 1: CGContextMoveToPoint(ctx, cmd.x, cmd.y); break;
            case 2: CGContextAddLineToPoint(ctx, cmd.x, cmd.y); break;
            case 3: CGContextAddCurveToPoint(ctx, cmd.a, cmd.b, cmd.c, cmd.d, cmd.x, cmd.y); break;
            case 4: Paint(ctx, cmd); break;
            case 5:
                CGContextAddEllipseInRect(ctx, CGRectMake(cmd.x - cmd.a, cmd.y - cmd.b, 2 * cmd.a, 2 * cmd.b));
                Paint(ctx, cmd);
                break;
            case 6:
                CGContextSaveGState(ctx);
                CGContextTranslateCTM(ctx, cmd.x, cmd.y);
                CGContextRotateCTM(ctx, cmd.a);
                CGContextScaleCTM(ctx, cmd.b, cmd.c);
                break;
            case 7: CGContextRestoreGState(ctx); break;
        }
    }
    CGContextRestoreGState(ctx);
    return true;
}

void ClipDude(CGContextRef ctx, CGPoint center, CGFloat size, dudes_Pose pose) {
    if (pose.clip != 0) {
        CGFloat edge = center.x + pose.clip_at * size / 100, far = center.x + pose.clip * size * 2;
        CGContextClipToRect(ctx, CGRectMake(fmin(edge, far), center.y - size, fmax(0, (far - edge) * pose.clip), size * 2));
        return;
    }
    if (pose.sunk <= 0) return;
    CGFloat top = center.y - size, ledge = center.y + (DUDE_FOOT - pose.sunk) * size / 100;
    CGContextClipToRect(ctx, CGRectMake(center.x - size, top, size * 2, fmax(0, ledge - top)));
}

bool DrawClassic(CGContextRef ctx, CGPoint center, CGFloat size, unsigned pet, dudes_Pose pose) {
    return drawCommands(ctx, center, size, pet, pose, false);
}

bool DrawAccents(CGContextRef ctx, CGPoint center, CGFloat size, dudes_Pose pose) {
    return drawCommands(ctx, center, size, 0, pose, true);
}
