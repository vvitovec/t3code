#include <node_api.h>

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <objc/runtime.h>

@interface T3NotchWindowState : NSObject
@property(nonatomic) NSRect frame;
@property(nonatomic) NSUInteger styleMask;
@property(nonatomic) NSWindowCollectionBehavior collectionBehavior;
@property(nonatomic) NSInteger level;
@property(nonatomic) BOOL movable;
@property(nonatomic) BOOL hasShadow;
@property(nonatomic) BOOL opaque;
@property(nonatomic) BOOL canHide;
@property(nonatomic) CGFloat alphaValue;
@property(nonatomic) NSRect contentViewFrame;
@property(nonatomic) NSUInteger contentViewAutoresizingMask;
@property(nonatomic) NSApplicationPresentationOptions presentationOptions;
@property(nonatomic) BOOL nativeFullscreen;
@end

@implementation T3NotchWindowState
@end

@interface T3NotchZoomButtonTarget : NSObject
@property(nonatomic) napi_env env;
@property(nonatomic) napi_ref callbackRef;
- (instancetype)initWithEnv:(napi_env)env callback:(napi_value)callback;
- (void)handleZoomButton:(id)sender;
@end

@implementation T3NotchZoomButtonTarget
- (instancetype)initWithEnv:(napi_env)env callback:(napi_value)callback {
  self = [super init];
  if (self) {
    _env = env;
    napi_create_reference(env, callback, 1, &_callbackRef);
  }
  return self;
}

- (void)dealloc {
  if (_callbackRef != nullptr) {
    napi_delete_reference(_env, _callbackRef);
    _callbackRef = nullptr;
  }
}

- (void)handleZoomButton:(id)sender {
  napi_handle_scope scope;
  if (napi_open_handle_scope(_env, &scope) != napi_ok) {
    return;
  }

  napi_value callback;
  if (napi_get_reference_value(_env, _callbackRef, &callback) == napi_ok) {
    napi_value global;
    napi_get_global(_env, &global);
    napi_value result;
    napi_call_function(_env, global, callback, 0, nullptr, &result);

    bool pending = false;
    napi_is_exception_pending(_env, &pending);
    if (pending) {
      napi_value ignored;
      napi_get_and_clear_last_exception(_env, &ignored);
    }
  }

  napi_close_handle_scope(_env, scope);
}
@end

static char T3NotchZoomButtonTargetKey;

static NSMutableDictionary<NSValue *, T3NotchWindowState *> *CustomFullscreenStates() {
  static NSMutableDictionary<NSValue *, T3NotchWindowState *> *states;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    states = [[NSMutableDictionary alloc] init];
  });
  return states;
}

static napi_value Undefined(napi_env env) {
  napi_value value;
  napi_get_undefined(env, &value);
  return value;
}

static napi_value Null(napi_env env) {
  napi_value value;
  napi_get_null(env, &value);
  return value;
}

static napi_value NapiBoolean(napi_env env, bool input) {
  napi_value value;
  napi_get_boolean(env, input, &value);
  return value;
}

static napi_value Number(napi_env env, double input) {
  napi_value value;
  napi_create_double(env, input, &value);
  return value;
}

static napi_value String(napi_env env, NSString *input) {
  napi_value value;
  const char *utf8 = input == nil ? "" : [input UTF8String];
  napi_create_string_utf8(env, utf8, NAPI_AUTO_LENGTH, &value);
  return value;
}

static void SetNamed(napi_env env, napi_value object, const char *name, napi_value value) {
  napi_set_named_property(env, object, name, value);
}

static napi_value RectObject(napi_env env, NSRect rect) {
  napi_value object;
  napi_create_object(env, &object);
  SetNamed(env, object, "x", Number(env, rect.origin.x));
  SetNamed(env, object, "y", Number(env, rect.origin.y));
  SetNamed(env, object, "width", Number(env, rect.size.width));
  SetNamed(env, object, "height", Number(env, rect.size.height));
  SetNamed(env, object, "maxX", Number(env, NSMaxX(rect)));
  SetNamed(env, object, "maxY", Number(env, NSMaxY(rect)));
  return object;
}

static napi_value InsetsObject(napi_env env, NSEdgeInsets insets) {
  napi_value object;
  napi_create_object(env, &object);
  SetNamed(env, object, "top", Number(env, insets.top));
  SetNamed(env, object, "left", Number(env, insets.left));
  SetNamed(env, object, "bottom", Number(env, insets.bottom));
  SetNamed(env, object, "right", Number(env, insets.right));
  return object;
}

static NSWindow *WindowFromHandle(napi_env env, napi_value handle) {
  bool isBuffer = false;
  napi_is_buffer(env, handle, &isBuffer);
  if (!isBuffer) {
    return nil;
  }

  void *data = nullptr;
  size_t length = 0;
  napi_get_buffer_info(env, handle, &data, &length);
  if (data == nullptr || length < sizeof(void *)) {
    return nil;
  }

  void *viewPointer = *reinterpret_cast<void **>(data);
  if (viewPointer == nullptr) {
    return nil;
  }

  NSView *view = (__bridge NSView *)viewPointer;
  return [view window];
}

static NSScreen *ScreenForWindow(NSWindow *window) {
  NSScreen *screen = [window screen];
  if (screen == nil) {
    screen = [NSScreen mainScreen];
  }
  return screen;
}

static CGDirectDisplayID DisplayIdForScreen(NSScreen *screen) {
  NSNumber *screenNumber = [[screen deviceDescription] objectForKey:@"NSScreenNumber"];
  if (screenNumber == nil) {
    return 0;
  }
  return static_cast<CGDirectDisplayID>([screenNumber unsignedIntValue]);
}

static NSEdgeInsets SafeAreaInsetsForScreen(NSScreen *screen) {
  if (![screen respondsToSelector:@selector(safeAreaInsets)]) {
    return NSEdgeInsetsMake(0, 0, 0, 0);
  }
  return [screen safeAreaInsets];
}

static NSRect AuxiliaryTopLeftAreaForScreen(NSScreen *screen) {
  if (![screen respondsToSelector:@selector(auxiliaryTopLeftArea)]) {
    return NSZeroRect;
  }
  return [screen auxiliaryTopLeftArea];
}

static NSRect AuxiliaryTopRightAreaForScreen(NSScreen *screen) {
  if (![screen respondsToSelector:@selector(auxiliaryTopRightArea)]) {
    return NSZeroRect;
  }
  return [screen auxiliaryTopRightArea];
}

static napi_value ScreenInfoObject(napi_env env, NSScreen *screen) {
  NSRect frame = [screen frame];
  NSRect visibleFrame = [screen visibleFrame];
  NSEdgeInsets safeInsets = SafeAreaInsetsForScreen(screen);
  NSRect auxiliaryTopLeft = AuxiliaryTopLeftAreaForScreen(screen);
  NSRect auxiliaryTopRight = AuxiliaryTopRightAreaForScreen(screen);
  CGDirectDisplayID displayId = DisplayIdForScreen(screen);
  BOOL builtIn = displayId != 0 && CGDisplayIsBuiltin(displayId);

  CGFloat leftMaxX = NSMaxX(auxiliaryTopLeft);
  CGFloat rightMinX = NSMinX(auxiliaryTopRight);
  if (rightMinX < leftMaxX) {
    CGFloat tmp = rightMinX;
    rightMinX = leftMaxX;
    leftMaxX = tmp;
  }

  CGFloat topStripHeight = MAX(safeInsets.top, MAX(auxiliaryTopLeft.size.height, auxiliaryTopRight.size.height));
  CGFloat notchGapWidth = MAX(0, rightMinX - leftMaxX);
  NSRect notchGap = NSMakeRect(leftMaxX, NSMaxY(frame) - topStripHeight, notchGapWidth, topStripHeight);
  BOOL hasAuxiliaryAreas = !NSIsEmptyRect(auxiliaryTopLeft) && !NSIsEmptyRect(auxiliaryTopRight);
  BOOL hasNotch = builtIn && hasAuxiliaryAreas && topStripHeight > 0.5 && notchGapWidth > 0.5;

  napi_value object;
  napi_create_object(env, &object);
  SetNamed(env, object, "frame", RectObject(env, frame));
  SetNamed(env, object, "visibleFrame", RectObject(env, visibleFrame));
  SetNamed(env, object, "safeAreaInsets", InsetsObject(env, safeInsets));
  SetNamed(env, object, "auxiliaryTopLeftArea", RectObject(env, auxiliaryTopLeft));
  SetNamed(env, object, "auxiliaryTopRightArea", RectObject(env, auxiliaryTopRight));
  SetNamed(env, object, "notchGap", RectObject(env, notchGap));
  SetNamed(env, object, "topStripHeight", Number(env, topStripHeight));
  SetNamed(env, object, "displayId", Number(env, displayId));
  SetNamed(env, object, "builtIn", NapiBoolean(env, builtIn));
  SetNamed(env, object, "hasNotch", NapiBoolean(env, hasNotch));
  return object;
}

static NSValue *WindowKey(NSWindow *window) {
  return [NSValue valueWithPointer:(__bridge const void *)(window)];
}

static napi_value GetScreenInfo(napi_env env, napi_callback_info info) {
  @autoreleasepool {
    size_t argc = 1;
    napi_value argv[1];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 1) {
      return Null(env);
    }

    NSWindow *window = WindowFromHandle(env, argv[0]);
    NSScreen *screen = window == nil ? [NSScreen mainScreen] : ScreenForWindow(window);
    if (screen == nil) {
      return Null(env);
    }

    return ScreenInfoObject(env, screen);
  }
}

static napi_value IsCustomFullscreen(napi_env env, napi_callback_info info) {
  @autoreleasepool {
    size_t argc = 1;
    napi_value argv[1];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 1) {
      return NapiBoolean(env, false);
    }

    NSWindow *window = WindowFromHandle(env, argv[0]);
    if (window == nil) {
      return NapiBoolean(env, false);
    }

    return NapiBoolean(env, [CustomFullscreenStates() objectForKey:WindowKey(window)] != nil);
  }
}

static napi_value EnterResult(napi_env env, bool entered, NSString *reason, NSScreen *screen) {
  napi_value object;
  napi_create_object(env, &object);
  SetNamed(env, object, "entered", NapiBoolean(env, entered));
  SetNamed(env, object, "reason", String(env, reason));
  if (screen != nil) {
    SetNamed(env, object, "screen", ScreenInfoObject(env, screen));
  }
  return object;
}

static napi_value EnterCustomFullscreen(napi_env env, napi_callback_info info) {
  @autoreleasepool {
    size_t argc = 1;
    napi_value argv[1];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 1) {
      return EnterResult(env, false, @"missing-window-handle", nil);
    }

    NSWindow *window = WindowFromHandle(env, argv[0]);
    if (window == nil) {
      return EnterResult(env, false, @"missing-window", nil);
    }

    NSScreen *screen = ScreenForWindow(window);
    if (screen == nil) {
      return EnterResult(env, false, @"missing-screen", nil);
    }

    napi_value screenInfo = ScreenInfoObject(env, screen);
    napi_value hasNotchValue;
    napi_get_named_property(env, screenInfo, "hasNotch", &hasNotchValue);
    bool hasNotch = false;
    napi_get_value_bool(env, hasNotchValue, &hasNotch);
    if (!hasNotch) {
      return EnterResult(env, false, @"not-notched-built-in-display", screen);
    }

    NSMutableDictionary<NSValue *, T3NotchWindowState *> *states = CustomFullscreenStates();
    NSValue *key = WindowKey(window);
    if ([states objectForKey:key] != nil) {
      return EnterResult(env, true, @"already-entered", screen);
    }

    @try {
      T3NotchWindowState *state = [[T3NotchWindowState alloc] init];
      state.frame = [window frame];
      state.styleMask = [window styleMask];
      state.collectionBehavior = [window collectionBehavior];
      state.level = [window level];
      state.movable = [window isMovable];
      state.hasShadow = [window hasShadow];
      state.opaque = [window isOpaque];
      state.canHide = [window canHide];
      state.alphaValue = [window alphaValue];
      state.presentationOptions = [NSApp presentationOptions];
      state.nativeFullscreen = ([window styleMask] & NSWindowStyleMaskFullScreen) == NSWindowStyleMaskFullScreen;
      NSView *contentView = [window contentView];
      if (contentView != nil) {
        state.contentViewFrame = [contentView frame];
        state.contentViewAutoresizingMask = [contentView autoresizingMask];
      }

      [states setObject:state forKey:key];

      [NSApp setPresentationOptions:NSApplicationPresentationHideDock | NSApplicationPresentationHideMenuBar];
      [window setStyleMask:NSWindowStyleMaskBorderless];
      [window setCollectionBehavior:[window collectionBehavior] | NSWindowCollectionBehaviorFullScreenAuxiliary];
      [window setMovable:NO];
      [window setCanHide:NO];
      [window setHasShadow:NO];
      [window setOpaque:YES];
      [window setAlphaValue:1.0];
      [window setFrame:[screen frame] display:YES animate:NO];
      [window makeKeyAndOrderFront:nil];

      return EnterResult(env, true, @"entered", screen);
    } @catch (NSException *exception) {
      [states removeObjectForKey:key];
      return EnterResult(env, false, [exception reason] ?: @"appkit-exception", screen);
    }
  }
}

static napi_value ExitCustomFullscreen(napi_env env, napi_callback_info info) {
  @autoreleasepool {
    size_t argc = 1;
    napi_value argv[1];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 1) {
      return NapiBoolean(env, false);
    }

    NSWindow *window = WindowFromHandle(env, argv[0]);
    if (window == nil) {
      return NapiBoolean(env, false);
    }

    NSMutableDictionary<NSValue *, T3NotchWindowState *> *states = CustomFullscreenStates();
    NSValue *key = WindowKey(window);
    T3NotchWindowState *state = [states objectForKey:key];
    if (state == nil) {
      return NapiBoolean(env, false);
    }

    @try {
      [NSApp setPresentationOptions:state.presentationOptions];
      [window setStyleMask:state.styleMask];
      [window setCollectionBehavior:state.collectionBehavior];
      [window setLevel:state.level];
      [window setMovable:state.movable];
      [window setCanHide:state.canHide];
      [window setHasShadow:state.hasShadow];
      [window setOpaque:state.opaque];
      [window setAlphaValue:state.alphaValue];

      NSView *contentView = [window contentView];
      if (contentView != nil) {
        [contentView setAutoresizingMask:state.contentViewAutoresizingMask];
        [contentView setFrame:state.contentViewFrame];
      }

      [window setFrame:state.frame display:YES animate:NO];
      [window makeKeyAndOrderFront:nil];
      [states removeObjectForKey:key];
      return NapiBoolean(env, true);
    } @catch (NSException *exception) {
      [states removeObjectForKey:key];
      return NapiBoolean(env, false);
    }
  }
}

static napi_value InstallWindowButtonHandler(napi_env env, napi_callback_info info) {
  @autoreleasepool {
    size_t argc = 2;
    napi_value argv[2];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 2) {
      return NapiBoolean(env, false);
    }

    napi_valuetype callbackType;
    napi_typeof(env, argv[1], &callbackType);
    if (callbackType != napi_function) {
      return NapiBoolean(env, false);
    }

    NSWindow *window = WindowFromHandle(env, argv[0]);
    if (window == nil) {
      return NapiBoolean(env, false);
    }

    NSButton *zoomButton = [window standardWindowButton:NSWindowZoomButton];
    if (zoomButton == nil) {
      return NapiBoolean(env, false);
    }

    T3NotchZoomButtonTarget *target =
        [[T3NotchZoomButtonTarget alloc] initWithEnv:env callback:argv[1]];
    objc_setAssociatedObject(window, &T3NotchZoomButtonTargetKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [zoomButton setTarget:target];
    [zoomButton setAction:@selector(handleZoomButton:)];
    return NapiBoolean(env, true);
  }
}

static napi_value Init(napi_env env, napi_value exports) {
  napi_property_descriptor descriptors[] = {
      {"getScreenInfo", nullptr, GetScreenInfo, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"enterCustomFullscreen", nullptr, EnterCustomFullscreen, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"exitCustomFullscreen", nullptr, ExitCustomFullscreen, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"isCustomFullscreen", nullptr, IsCustomFullscreen, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"installWindowButtonHandler", nullptr, InstallWindowButtonHandler, nullptr, nullptr, nullptr, napi_default, nullptr},
  };
  napi_define_properties(env, exports, sizeof(descriptors) / sizeof(descriptors[0]), descriptors);
  return exports;
}

NAPI_MODULE(NODE_GYP_MODULE_NAME, Init)
