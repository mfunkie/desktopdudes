// Orthographic renderer for the small transparent AppKit panel and preview files.
// Intersect rays with the posed ellipsoids only inside their projected bounds.
#import "Render.h"
#import <simd/simd.h>
#include <stdio.h>
#include <stdlib.h>

typedef simd_float3 V;
typedef simd_float3x3 Basis;
typedef struct { V origin; Basis rotation; } Joint;
// Save the surface before lighting. Fur can then join across bones without
// an independent highlight or occlusion band on every shape.
typedef struct {
    V normal;
    float depth, grain, blend;
    uint8_t red, green, blue, visible;
    unsigned material;
} Pixel;
typedef struct { Pixel *pixels; int n; float scale; } Surface;

static inline V v(float x, float y, float z) { return (V){x,y,z}; }
static inline float saturate(float x) { return fminf(1, fmaxf(0,x)); }
static inline uint8_t byte(float x) { return (uint8_t)fminf(255,fmaxf(0,x)); }
static inline float square(float x) { return x*x; }
static inline Basis rotate(V axis, float angle) {
    return simd_matrix3x3(simd_quaternion(angle,axis));
}

// Anchor the grain in model space so it travels with the coat.
static inline float fiber(V p) {
    uint32_t h = (uint32_t)(int)(p.x*2.7f) * 73856093u ^
                 (uint32_t)(int)(p.y*1.4f) * 19349663u ^
                 (uint32_t)(int)(p.z*2.7f) * 83492791u;
    h = (h ^ (h >> 16)) * 0x45d9f3bu;
    return (float)(h >> 24) / 255.f - 0.5f;
}

static inline V shade(Pixel p) {
    V n = p.normal;
    V pigment = v(p.red,p.green,p.blue);
    unsigned material = p.material;
    float grain = p.grain;
    V key = v(-0.44f,0.69f,0.57f);
    float light = saturate((simd_dot(n,key)+0.5f)*0.71f);
    float rim = square(1-n.z) * saturate(0.7f+n.y);
    float glint = saturate(simd_dot(n,v(-0.24f,0.38f,0.89f)));
    glint *= glint; glint *= glint; glint *= glint;
    V rgb = pigment * (v(.58f,.53f,.57f) + v(.54f,.54f,.47f)*light);
    rgb += v(8,10,18)*saturate(-n.y) + v(56,58,68)*rim;
    switch (material) {
        case 0: rgb += (pigment*.10f + 16)*grain + 7*glint; break;
        case 1: rgb += 17*glint; break;
        case 2: rgb = pigment + v(35,34,56)*saturate(n.y) + 58*glint*glint; break;
        case 3: rgb = pigment; break;
        case 4: rgb += v(85,90,110)*glint*glint; break;
    }
    return rgb;
}

// A polynomial smooth maximum of the two front surfaces. Blend normals
// across a wider band than the coat markings. Never merge eyes or accessories.
static inline void joinSurface(Pixel *p, float z, V normal, V color, unsigned material,
                               float grain, float blend) {
    if(p->visible) {
        float delta=z-p->depth;
        float width=fminf(p->blend,blend);
        if(delta<=-width) return;
        if(delta<width) {
            float t=.5f+.5f*delta/width;
            V sum=p->normal*(1-t)+normal*t;
            normal=simd_normalize(sum);
            float mix=saturate(.5f+1.3f*delta/width);
            color=v(p->red,p->green,p->blue)*(1-mix)+color*mix;
            grain=p->grain*(1-t)+grain*t;
            z=p->depth+delta*t+width*t*(1-t);
        }
    }
    *p=(Pixel){.normal=normal,.depth=z,.blend=blend,.grain=grain,
               .red=byte(color.x),.green=byte(color.y),.blue=byte(color.z),
               .visible=1,.material=material};
}

static void ellipsoid(Surface s, V center, Basis basis, V radii, unsigned color, unsigned material) {
    Basis rows = simd_transpose(basis);
    V ax = rows.columns[0]/radii, ay = rows.columns[1]/radii, az = rows.columns[2]/radii;
    float width = simd_length(rows.columns[0]*radii) + 0.5f;
    float height = simd_length(rows.columns[1]*radii) + 0.5f;
    float half = s.n*0.5f;
    int left = fmaxf(0, floorf(half+(center.x-width)*s.scale));
    int right = fminf(s.n, ceilf(half+(center.x+width)*s.scale));
    int bottom = fmaxf(0, floorf(half+(center.y-height)*s.scale));
    int top = fminf(s.n, ceilf(half+(center.y+height)*s.scale));
    float inv = 1.f/simd_length_squared(az);
    float blend = material==0 ? fminf(6.5f,simd_reduce_min(radii)*.85f) : 0;
    float step = 1.f/s.scale;
    V pigment = v(color>>16,(color>>8)&255,color&255);
    for(int y=bottom;y<top;y++) {
        V dy = ay*((y+.5f-half)*step-center.y);
        for(int x=left;x<right;x++) {
            V origin = ax*((x+.5f-half)*step-center.x)+dy;
            // Closest point on the ray in the ellipsoid's unit sphere.
            float z = -simd_dot(origin,az)*inv;
            V local = origin+az*z;
            float disc = 1.f-simd_length_squared(local);
            if(disc<=0) continue;
            float dz = sqrtf(disc*inv);
            float depth = center.z+z+dz;
            Pixel *p = &s.pixels[y*s.n+x];
            if(p->visible && p->depth>=depth+blend) continue;
            local += az*dz;
            float grain = 0;
            if(material==0) {
                grain = fiber(local*radii);
                if(disc < 0.075f && grain < .20f-10*disc) continue;
            }
            V normal = simd_normalize(simd_mul(basis,local/radii));
            joinSurface(p,depth,normal,pigment,material,grain,blend);
        }
    }
}

// A continuously tapered sweep for the legs and tail. Maximize the front
// depth along the projected segment, including the two rounded end caps.
static void sweep(Surface s, V from, V to, float r0, float r1, unsigned color,
                  const Basis *ear, unsigned tip) {
    V axis=to-from;
    float half=s.n*.5f, dr=r1-r0;
    float k=axis.x*axis.x + axis.y*axis.y - dr*dr;
    float radius=fmaxf(r0,r1);
    V low=simd_min(from,to)-radius, high=simd_max(from,to)+radius;
    int left=fmaxf(0,floorf(half+low.x*s.scale));
    int right=fminf(s.n,ceilf(half+high.x*s.scale));
    int bottom=fmaxf(0,floorf(half+low.y*s.scale));
    int top=fminf(s.n,ceilf(half+high.y*s.scale));
    V pigment=v(color>>16,(color>>8)&255,color&255);
    float blend=radius<1 ? 0 : fminf(5,radius*.86f);
    for(int y=bottom;y<top;y++) for(int x=left;x<right;x++) {
        float u=(x+.5f-half)/s.scale-from.x, w=(y+.5f-half)/s.scale-from.y;
        float t;
        if(k>0.001f) {
            float b=u*axis.x+w*axis.y+r0*dr;
            float q=r0*r0-u*u-w*w+b*b/k;
            if(q<=0) continue;
            t=saturate(b/k+axis.z*sqrtf(q/(k*(k+axis.z*axis.z))));
        } else {
            // End-on sweeps can project to nested circles.
            float q0=r0*r0-u*u-w*w;
            float q1=r1*r1-square(u-axis.x)-square(w-axis.y);
            t=q1>=0 && (q0<0 || axis.z+sqrtf(q1)>sqrtf(q0)) ? 1 : 0;
        }
        float r=r0+t*dr;
        u-=axis.x*t;
        w-=axis.y*t;
        float disc=r*r-u*u-w*w;
        if(disc<=0) continue;
        float dz=sqrtf(disc);
        V local=v(u,w,dz);
        float grain=fiber(local);
        V normal=local/r;
        V coat=pigment;
        if (ear) {
            V n=simd_mul(simd_transpose(*ear),normal);
            // Convert the surface point back to the ear's moving frame.
            float height=simd_dot(local+axis*t,ear->columns[1]);
            float h=height/simd_length(axis);
            float dark=saturate((h-0.70f)*18);
            coat=coat*(1-dark)+v(tip>>16,(tip>>8)&255,tip&255)*dark;
            float inset=saturate((n.z-0.68f)*14) * saturate((h-0.14f)*14) *
                        saturate((0.81f-h)*18);
            coat=coat*(1-inset)+v(251,143,149)*inset;
        }
        joinSurface(&s.pixels[y*s.n+x],from.z+axis.z*t+dz,normal,coat,0,grain,blend);
    }
}

static void renderParts(Surface s, const dudes_Part *parts, size_t count) {
    Joint stack[12] = {{.rotation=matrix_identity_float3x3}};
    int depth = 0;
    for(size_t i=0; i<count; i++) {
        dudes_Part p=parts[i];
        Joint parent=stack[depth];
        V point=parent.origin+simd_mul(parent.rotation,v(p.x,p.y,p.z));
        switch(p.op) {
            case 1: {
                Basis local=simd_mul(rotate(v(0,1,0),p.b),simd_mul(rotate(v(1,0,0),p.a),rotate(v(0,0,1),p.c)));
                if (depth>=11) return;
                stack[++depth]=(Joint){point,simd_mul(parent.rotation,local)};
                break;
            }
            case 2: if(depth==0) return; depth--; break;
            case 3: ellipsoid(s,point,parent.rotation,v(p.a,p.b,p.c),p.color,p.material); break;
            case 4:
            case 5: {
                V tip=parent.origin+simd_mul(parent.rotation,v(p.a,p.b,p.c));
                sweep(s,point,tip,p.radius,p.tip_radius,p.color,p.op==5?&parent.rotation:NULL,p.material);
                break;
            }
        }
    }
}

// Subtle contact shading under the chin, between the paws and at the ears.
static float occlusion(Surface s, int x, int y, float d) {
    int stride = (int)ceilf(s.scale*2.8f);
    if(x<stride || x>=s.n-stride || y<stride || y>=s.n-stride) return 1.f;
    int offsets[]={stride,-stride,s.n*stride,-s.n*stride};
    float shade=0;
    for(int j=0;j<4;j++) {
        Pixel neighbor=s.pixels[y*s.n+x+offsets[j]];
        if(neighbor.visible) shade+=saturate((neighbor.depth-d-2.f)*.18f);
    }
    return 1.f-shade*.082f;
}

static void releasePixels(void *info, void *data) { (void)info; free(data); }

static CGImageRef imageForParts(const dudes_Part *parts, size_t count, int n) {
    // Supersample the small silhouettes and resolve directly into premultiplied RGBA.
    int samples=n<=320?2:1;
    Surface s={.n=n*samples,.scale=n*samples/150.f};
    s.pixels=calloc(s.n*s.n,sizeof(Pixel));
    uint8_t *rgba=calloc(n*n,4);
    if(!s.pixels || !rgba) { free(s.pixels); free(rgba); return NULL; }
    renderParts(s,parts,count);
    for(int y=0;y<n;y++) for(int x=0;x<n;x++) {
        V rgb=v(0,0,0);
        int alpha=0;
        for(int j=0;j<samples;j++) for(int i=0;i<samples;i++) {
            int u=x*samples+i,w=y*samples+j;
            Pixel p=s.pixels[w*s.n+u];
            if(p.visible) {
                rgb+=shade(p)*occlusion(s,u,w,p.depth);
                alpha+=255;
            }
        }
        int at=((n-1-y)*n+x)*4;
        rgb/=samples*samples;
        rgba[at]=byte(rgb.x); rgba[at+1]=byte(rgb.y); rgba[at+2]=byte(rgb.z);
        rgba[at+3]=alpha/(samples*samples);
    }
    free(s.pixels);
    CGColorSpaceRef cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bitmap=CGBitmapContextCreateWithData(rgba,n,n,8,4*n,cs,
        (CGBitmapInfo)kCGImageAlphaPremultipliedLast,releasePixels,NULL);
    CGColorSpaceRelease(cs);
    if(!bitmap) { free(rgba); return NULL; }
    CGImageRef image=CGBitmapContextCreateImage(bitmap);
    CGContextRelease(bitmap);
    return image;
}

static void groundShadow(CGContextRef ctx, CGFloat lift) {
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx,2,34);
    CGContextScaleCTM(ctx,40-lift*7,10-lift*3);
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceGray();
    CGFloat gray[]={0.07,0.24-0.10*lift,0.08,0};
    CGGradientRef falloff=CGGradientCreateWithColorComponents(cs,gray,NULL,2);
    CGContextDrawRadialGradient(ctx,falloff,CGPointZero,0,CGPointZero,1,0);
    CGGradientRelease(falloff);
    CGColorSpaceRelease(cs);
    CGContextRestoreGState(ctx);
}

bool DrawDude(CGContextRef ctx, CGPoint center, CGFloat size, unsigned pet, dudes_Pose pose) {
    dudes_Part parts[256];
    size_t count=dude_model(&pose,pet,parts,256);
    if(blood_last_trap_code() || !count) return DrawClassic(ctx,center,size,pet,pose);
    CGAffineTransform ctm=CGContextGetCTM(ctx);
    int n=(int)ceil(fmin(1536,fmax(48,size*1.5*hypot(ctm.a,ctm.b))));
    CGImageRef image=imageForParts(parts,count,n);
    if(!image) return DrawClassic(ctx,center,size,pet,pose);
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx,center.x,center.y);
    CGContextScaleCTM(ctx,size/100,size/100);
    if(!pose.aloft) groundShadow(ctx,pose.perched?0:fmax(pose.stride,sin(pose.spin*.5)));
    CGContextSaveGState(ctx);
    CGContextScaleCTM(ctx,1,-1);
    CGContextDrawImage(ctx,CGRectMake(-75,-75,150,150),image);
    CGContextRestoreGState(ctx);
    CGImageRelease(image);
    CGContextRestoreGState(ctx);
    if (pose.dizzy > 0 || pose.reach > 0.4 || pose.sleep > 0.4) {
        return DrawAccents(ctx, center, size, pose);
    }
    return true;
}
