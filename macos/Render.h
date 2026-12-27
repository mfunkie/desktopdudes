#import <CoreGraphics/CoreGraphics.h>
#import "dudes.h"

// The caller supplies a top-left coordinate system. Returns false on a Blood trap.
bool DrawClassic(CGContextRef ctx, CGPoint center, CGFloat size, unsigned pet, dudes_Pose pose);
bool DrawDude(CGContextRef ctx, CGPoint center, CGFloat size, unsigned pet, dudes_Pose pose);
bool DrawAccents(CGContextRef ctx, CGPoint center, CGFloat size, dudes_Pose pose);
