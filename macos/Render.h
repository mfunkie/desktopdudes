#import <CoreGraphics/CoreGraphics.h>
#import "dudes.h"

// Paws rest this far below the centre, in 1/100 pet sizes. explore.blood has the same number.
#define DUDE_FOOT 36.0

// The caller supplies a top-left coordinate system. Returns false on a Blood trap.
bool DrawClassic(CGContextRef ctx, CGPoint center, CGFloat size, unsigned pet, dudes_Pose pose);
bool DrawDude(CGContextRef ctx, CGPoint center, CGFloat size, unsigned pet, dudes_Pose pose);
// Hide whatever has ducked behind the ledge. Call before setting a shadow or layer.
void ClipDude(CGContextRef ctx, CGPoint center, CGFloat size, dudes_Pose pose);
bool DrawAccents(CGContextRef ctx, CGPoint center, CGFloat size, dudes_Pose pose);
