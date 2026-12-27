#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import "Render.h"
#include <assert.h>
#include <math.h>

static double ease(double t) {
    t = fmin(1, fmax(0, t));
    return t*t*(3-2*t);
}

static void pointer(CGContextRef ctx, double x, double y, double tap) {
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx,x,y);
    if(tap >= 0 && tap <= 1) {
        double r=5+tap*33;
        CGContextSetRGBStrokeColor(ctx,.95,.32,.17,1-tap);
        CGContextSetLineWidth(ctx,3);
        CGContextStrokeEllipseInRect(ctx,CGRectMake(-r,-r,2*r,2*r));
    }
    const CGPoint arrow[]={{0,0},{1,27},{8,20},{13,31},{18.5,28.5},{13.5,18},{23,18}};
    CGContextSetLineJoin(ctx,kCGLineJoinRound);
    CGContextAddLines(ctx,arrow,sizeof arrow/sizeof *arrow);
    CGContextClosePath(ctx);
    CGContextSetRGBFillColor(ctx,.1,.08,.16,1);
    CGContextSetRGBStrokeColor(ctx,1,1,1,1);
    CGContextSetLineWidth(ctx,2.5);
    CGContextDrawPath(ctx,kCGPathFillStroke);
    CGContextRestoreGState(ctx);
}

// Scripted input through the same simulation and drawing functions used by AppKit.
static const int W=384,H=256;
static const unsigned pets[]={0,1,2,0};
static const unsigned backgrounds[]={0xFFE3AD,0xBCEBE0,0xF9CDD8,0xD4D2FF};

static void frame(CGContextRef c, int mode, int i, int fps, dudes_State *state) {
    double t=(double)i/fps, x=106, y=190, pulse=-1;
    bool click=false, scroll=false;
    if(mode==0) {
        x+=60*ease((t-.08)/.52)-112*ease((t-.6)/.65)+52*ease((t-1.88)/.5);
        y-=26*sin(2*M_PI*ease((t-.08)/1.18));
        click=i==fps*14/10 || i==fps*25/10;
        pulse=(t-(t>=2.5?2.5:1.4))/.36;
    }
    if(mode==1) {
        scroll=i==fps*4/10 || i==fps*15/10;
        x+=36*sin(M_PI*ease((t-.45)/1.82));
    }
    if(mode==2 && t>=.2 && t<.8) x+=51*sin((t-.2)*10*M_PI);
    if(mode==3 && t>=2.3) x+=38*sin(M_PI*ease((t-2.3)/.57));
    dudes_Sample m={.time=10+t, .x=500+x, .y=500-y, .right=1600, .top=1200,
                    .size=152, .clicked=click, .scrolled=scroll};
    dudes_Pose pose=dude_step(state,&m);
    assert(!blood_last_trap_code());
    if(i<0) return;
    unsigned color=backgrounds[mode];
    CGContextSetRGBFillColor(c,(color>>16)/255.,(color>>8&255)/255.,(color&255)/255.,1);
    CGContextFillRect(c,CGRectMake(0,0,W,H));
    bool drawn=DrawDude(c,CGPointMake(pose.x-500,500-pose.y),m.size,pets[mode],pose);
    if(!drawn) exit(1);
    pointer(c,x,y,pulse);
}

static void episode(int mode, NSString *name, int fps, int width, BOOL gif) {
    int height=width*H/W, count=3*fps;
    CGColorSpaceRef rgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx=CGBitmapContextCreate(NULL,width,height,8,0,rgb,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    if(!ctx) exit(1);
    CGContextTranslateCTM(ctx,0,height);
    CGContextScaleCTM(ctx,(double)width/W,-(double)height/H);
    CGImageDestinationRef dst=NULL;
    if(gif) {
        NSURL *url=[NSURL fileURLWithPath:[name stringByAppendingString:@".gif"]];
        dst=CGImageDestinationCreateWithURL((__bridge CFURLRef)url,CFSTR("com.compuserve.gif"),count,NULL);
        if(!dst) exit(1);
        NSDictionary *props=@{(__bridge NSString*)kCGImagePropertyGIFDictionary:@{(__bridge NSString*)kCGImagePropertyGIFLoopCount:@0}};
        CGImageDestinationSetProperties(dst,(__bridge CFDictionaryRef)props);
    }
    NSDictionary *delay=@{(__bridge NSString*)kCGImagePropertyGIFDictionary:@{(__bridge NSString*)kCGImagePropertyGIFDelayTime:@(1./fps)}};
    dudes_State state={0};
    for(int i=mode==3?-fps*15/2:0;i<count;i++) @autoreleasepool {
        frame(ctx,mode,i,fps,&state);
        if(i<0) continue;
        CGImageRef image=CGBitmapContextCreateImage(ctx);
        if(gif) CGImageDestinationAddImage(dst,image,(__bridge CFDictionaryRef)delay);
        else {
            NSString *file=[NSString stringWithFormat:@"%@-%04d.png",name,i];
            NSURL *url=[NSURL fileURLWithPath:file];
            CGImageDestinationRef png=CGImageDestinationCreateWithURL((__bridge CFURLRef)url,CFSTR("public.png"),1,NULL);
            if(!png) exit(1);
            CGImageDestinationAddImage(png,image,NULL);
            if(!CGImageDestinationFinalize(png)) exit(1);
            CFRelease(png);
        }
        CGImageRelease(image);
    }
    if(dst) {
        if(!CGImageDestinationFinalize(dst)) exit(1);
        CFRelease(dst);
    }
    CGContextRelease(ctx);
    NSLog(@"%@ · %d frames at %d fps",name,count,fps);
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if(argc!=5) return 2;
        NSArray *names=@[@"Pip-tap",@"Maple-roll",@"Mochi-shake",@"Pip-nap"];
        int fps=atoi(argv[2]), width=atoi(argv[3]);
        if(fps<=0 || fps>120 || width<96 || width>1920) return 2;
        for (int i=0;i<4;i++) {
            episode(i, [@(argv[1]) stringByAppendingPathComponent:names[i]], fps, width, strcmp(argv[4],"gif")==0);
        }
    }
}
