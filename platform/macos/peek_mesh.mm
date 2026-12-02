// File purpose: Validates Core Animation mesh transform ABI at runtime and applies/clears
// mesh deformations safely with exception guards.

#import "platform/macos/peek_mesh.h"
#import <dlfcn.h>
#import <math.h>
#import <objc/runtime.h>

typedef struct {
  CGFloat x;
  CGFloat y;
  CGFloat z;
} SlatePeekMeshRawPoint;

typedef struct {
  CGPoint from;
  SlatePeekMeshRawPoint to;
} SlatePeekMeshRawVertex;

typedef struct {
  unsigned int indices[4];
  float w[4];
} SlatePeekMeshRawFace;

typedef id (*SlatePeekMeshMakeFn)(Class, SEL, NSUInteger, const SlatePeekMeshRawVertex *, NSUInteger, const SlatePeekMeshRawFace *, NSString *);
typedef void (*SlatePeekMeshSetFn)(id, SEL, id);
typedef id (*SlatePeekMeshGetFn)(id, SEL);
typedef SlatePeekMeshRawVertex (*SlatePeekMeshReadFn)(id, SEL, NSUInteger);

static const NSUInteger kSlatePeekMaxGrid = 64;
static NSString *const kSlatePeekFactoryEncoding = @"@56@0:8Q16r^{CAMeshVertex={CGPoint=dd}{CAPoint3D=ddd}}24Q32r^{CAMeshFace=[4I][4f]}40@48";
static NSString *const kSlatePeekVertexReaderEncoding = @"{CAMeshVertex={CGPoint=dd}{CAPoint3D=ddd}}24@0:8Q16";
static NSString *const kSlatePeekLayerProperty = @"T@\"CAMeshTransform\",C";

static NSString *SlateUnqualifiedEncoding(const char *type) {
  if (!type) return @"";
  while (*type && strchr("rnNoORV", *type)) type++;
  return [NSString stringWithUTF8String:type] ?: @"";
}

static NSString *SlateArgumentType(Method method, unsigned int index) {
  char *type = method_copyArgumentType(method, index);
  NSString *text = SlateUnqualifiedEncoding(type);
  free(type);
  return text;
}

static NSString *SlateReturnType(Method method) {
  char *type = method_copyReturnType(method);
  NSString *text = SlateUnqualifiedEncoding(type);
  free(type);
  return text;
}

static BOOL SlateMatchesPattern(NSString *text, NSString *pattern) {
  NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
  return regex && [regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil;
}

static BOOL SlatePointeeSizeMatches(NSString *pointer, NSUInteger expected) {
  if (![pointer hasPrefix:@"^"]) return NO;
  NSUInteger size = 0, alignment = 0;
  @try {
    NSGetSizeAndAlignment([pointer substringFromIndex:1].UTF8String, &size, &alignment);
  } @catch (NSException *) {
    return NO;
  }
  return size == expected;
}

typedef struct {
  Class meshClass;
  SEL make;
  SEL set;
  SEL get;
  IMP makeIMP;
  NSString *depth;
  NSString *reason;
} SlatePeekMeshRuntime;

static SlatePeekMeshRuntime SlateInspectMeshRuntime(void) {
  SlatePeekMeshRuntime runtime = {0};
  Class meshClass = NSClassFromString(@"CAMeshTransform");
  if (!meshClass) return (runtime.reason = @"class", runtime);
  SEL make = NSSelectorFromString(@"meshTransformWithVertexCount:vertices:faceCount:faces:depthNormalization:");
  Method method = class_getClassMethod(meshClass, make);
  if (!method) return (runtime.reason = @"selector", runtime);
  if (method_getNumberOfArguments(method) != 7 || ![@(method_getTypeEncoding(method) ?: "") isEqualToString:kSlatePeekFactoryEncoding]) {
    return (runtime.reason = @"encoding", runtime);
  }
  NSString *returns = SlateReturnType(method);
  NSString *count = SlateArgumentType(method, 2);
  NSString *vertices = SlateArgumentType(method, 3);
  NSString *faceCount = SlateArgumentType(method, 4);
  NSString *faces = SlateArgumentType(method, 5);
  NSString *depth = SlateArgumentType(method, 6);
  if (![returns isEqualToString:@"@"] || ![count isEqualToString:@"Q"] || ![faceCount isEqualToString:@"Q"] || ![depth isEqualToString:@"@"]) {
    return (runtime.reason = @"encoding", runtime);
  }
  if (!SlateMatchesPattern(vertices, @"^\\^\\{[A-Za-z0-9_]*=\\{CGPoint=dd\\}\\{[A-Za-z0-9_]*=ddd\\}\\}$") ||
      !SlatePointeeSizeMatches(vertices, sizeof(SlatePeekMeshRawVertex))) {
    return (runtime.reason = @"layout", runtime);
  }
  if (!SlateMatchesPattern(faces, @"^\\^\\{[A-Za-z0-9_]*=\\[4I\\]\\[4f\\]\\}$") ||
      !SlatePointeeSizeMatches(faces, sizeof(SlatePeekMeshRawFace))) {
    return (runtime.reason = @"layout", runtime);
  }
  SEL set = NSSelectorFromString(@"setMeshTransform:");
  SEL get = NSSelectorFromString(@"meshTransform");
  Method setter = class_getInstanceMethod(CALayer.class, set);
  Method getter = class_getInstanceMethod(CALayer.class, get);
  if (!setter || !getter || method_getNumberOfArguments(setter) != 3 || ![SlateArgumentType(setter, 2) isEqualToString:@"@"] ||
      ![SlateReturnType(setter) isEqualToString:@"v"] || method_getNumberOfArguments(getter) != 2 || ![SlateReturnType(getter) isEqualToString:@"@"]) {
    return (runtime.reason = @"setter", runtime);
  }
  objc_property_t property = class_getProperty(CALayer.class, "meshTransform");
  if (!property || ![@(property_getAttributes(property) ?: "") isEqualToString:kSlatePeekLayerProperty]) {
    return (runtime.reason = @"setter", runtime);
  }
  SEL read = NSSelectorFromString(@"vertexAtIndex:");
  Method reader = class_getInstanceMethod(meshClass, read);
  if (!reader || ![@(method_getTypeEncoding(reader) ?: "") isEqualToString:kSlatePeekVertexReaderEncoding]) {
    return (runtime.reason = @"layout", runtime);
  }
  NSString *__unsafe_unretained *constant = (NSString *__unsafe_unretained *)dlsym(RTLD_DEFAULT, "kCADepthNormalizationNone");
  if (!constant || ![*constant isKindOfClass:NSString.class]) {
    return (runtime.reason = @"constant", runtime);
  }
  runtime.meshClass = meshClass;
  runtime.make = make;
  runtime.set = set;
  runtime.get = get;
  runtime.makeIMP = method_getImplementation(method);
  runtime.depth = *constant;

  const SlatePeekMeshRawVertex probe[4] = {
    {{0, 0}, {0.125, 0.25, 0}},
    {{1, 0}, {0.75, 0.0625, 0}},
    {{0, 1}, {0.5, 1, 0}},
    {{1, 1}, {1, 0.875, 0}},
  };
  const SlatePeekMeshRawFace face = {.indices = {0, 1, 3, 2}, .w = {0, 0, 0, 0}};
  @try {
    id mesh = ((SlatePeekMeshMakeFn)runtime.makeIMP)(meshClass, make, 4, probe, 1, &face, runtime.depth);
    if (![mesh isKindOfClass:meshClass]) return (runtime.reason = @"construction", runtime);
    for (NSUInteger i = 0; i < 4; i++) {
      const SlatePeekMeshRawVertex back = ((SlatePeekMeshReadFn)method_getImplementation(reader))(mesh, read, i);
      if (back.from.x != probe[i].from.x || back.from.y != probe[i].from.y ||
          back.to.x != probe[i].to.x || back.to.y != probe[i].to.y) {
        return (runtime.reason = @"layout", runtime);
      }
    }
  } @catch (NSException *) {
    return (runtime.reason = @"exception", runtime);
  }
  return runtime;
}

static const SlatePeekMeshRuntime *SlateGetMeshRuntime(void) {
  static SlatePeekMeshRuntime runtime;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    runtime = SlateInspectMeshRuntime();
  });
  return &runtime;
}

static inline BOOL SlateMeshFinite(double v, double lo, double hi) {
  return isfinite(v) && v >= lo && v <= hi;
}

@implementation SlatePeekMesh

+ (nullable NSString *)unavailableReason {
  return SlateGetMeshRuntime()->reason;
}

+ (nullable NSString *)applyToLayer:(CALayer *)layer
                             points:(const SlatePeekMeshPoint *)points
                               rows:(NSUInteger)rows
                            columns:(NSUInteger)columns {
  NSString *unavailable = [self unavailableReason];
  if (unavailable) return unavailable;
  if (!layer || !points || rows < 1 || columns < 1 || rows > kSlatePeekMaxGrid || columns > kSlatePeekMaxGrid) {
    return @"invalid";
  }
  const SlatePeekMeshRuntime *runtime = SlateGetMeshRuntime();
  const NSUInteger stride = columns + 1;
  const NSUInteger count = (rows + 1) * stride;
  const NSUInteger faceCount = rows * columns;
  SlatePeekMeshRawVertex *vertices = (SlatePeekMeshRawVertex *)calloc(count, sizeof(SlatePeekMeshRawVertex));
  SlatePeekMeshRawFace *faces = (SlatePeekMeshRawFace *)calloc(faceCount, sizeof(SlatePeekMeshRawFace));
  if (!vertices || !faces) {
    free(vertices);
    free(faces);
    return @"invalid";
  }
  NSString *failure = nil;
  for (NSUInteger i = 0; i < count && !failure; i++) {
    const SlatePeekMeshPoint p = points[i];
    if (!SlateMeshFinite(p.fromX, -1, 2) || !SlateMeshFinite(p.fromY, -1, 2) ||
        !SlateMeshFinite(p.toX, -4, 5) || !SlateMeshFinite(p.toY, -4, 5)) {
      failure = @"invalid";
      break;
    }
    vertices[i] = (SlatePeekMeshRawVertex){.from = CGPointMake(p.fromX, p.fromY), .to = {p.toX, p.toY, 0}};
  }
  for (NSUInteger r = 0; r < rows && !failure; r++) {
    for (NSUInteger c = 0; c < columns; c++) {
      const unsigned int a = (unsigned int)(r * stride + c);
      const unsigned int b = a + 1;
      const unsigned int d = (unsigned int)((r + 1) * stride + c);
      const unsigned int e = d + 1;
      if (e >= count) {
        failure = @"invalid";
        break;
      }
      faces[r * columns + c] = (SlatePeekMeshRawFace){.indices = {a, b, e, d}, .w = {0, 0, 0, 0}};
    }
  }
  if (!failure) {
    @try {
      id mesh = ((SlatePeekMeshMakeFn)runtime->makeIMP)(runtime->meshClass, runtime->make, count, vertices, faceCount, faces, runtime->depth);
      if (![mesh isKindOfClass:runtime->meshClass]) {
        failure = @"construction";
      } else {
        ((SlatePeekMeshSetFn)[layer methodForSelector:runtime->set])(layer, runtime->set, mesh);
      }
    } @catch (NSException *) {
      failure = @"exception";
    }
  }
  free(vertices);
  free(faces);
  if (failure) [self clearLayer:layer];
  return failure;
}

+ (void)clearLayer:(CALayer *)layer {
  const SlatePeekMeshRuntime *runtime = SlateGetMeshRuntime();
  if (!layer || runtime->reason) return;
  @try {
    ((SlatePeekMeshSetFn)[layer methodForSelector:runtime->set])(layer, runtime->set, nil);
  } @catch (NSException *) {
  }
}

+ (BOOL)layerHasMesh:(CALayer *)layer {
  const SlatePeekMeshRuntime *runtime = SlateGetMeshRuntime();
  if (!layer || runtime->reason) return NO;
  @try {
    return ((SlatePeekMeshGetFn)[layer methodForSelector:runtime->get])(layer, runtime->get) != nil;
  } @catch (NSException *) {
    return NO;
  }
}

@end
