// File purpose: Runtime-validated Core Animation mesh warp helper used by Link Peek for
// Genie-style entrance and dismissal transitions with automatic fallback when unavailable.

#pragma once
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct {
  double fromX;
  double fromY;
  double toX;
  double toY;
} SlatePeekMeshPoint;

@interface SlatePeekMesh : NSObject

+ (nullable NSString *)unavailableReason;
+ (nullable NSString *)applyToLayer:(CALayer *)layer
                             points:(const SlatePeekMeshPoint *)points
                               rows:(NSUInteger)rows
                            columns:(NSUInteger)columns;
+ (void)clearLayer:(CALayer *)layer;
+ (BOOL)layerHasMesh:(CALayer *)layer;

@end

NS_ASSUME_NONNULL_END
