// Real macOS glass behind the usage card. Lua's canvas can only paint colours; the glass that
// macOS 26 and later put behind their own widgets is a view, so glass.lua builds this small
// library (app/glass.sh) and loads it with package.loadlib, the way app.lua does the Dock menu.
//
// claude_buddy_glass(x, y, w, h, radius) finds this app's canvas window at that place (Lua's
// coordinates: from the top left of the main screen) and slips an NSGlassEffectView under its
// drawing. Returns 1 when the glass is there, 0 when this macOS has none or no window matched.
// The view belongs to the window and goes with it. Nothing here holds on to Lua.

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

// From the engine's Lua (LuaSkin), looked up when the library loads (-Wl,-U).
extern void lua_pushinteger(void *L, long long n);
extern double lua_tonumberx(void *L, int idx, int *isnum);

static char kGlass;

static BOOL place(NSRect want, double radius) {
  Class Glass = NSClassFromString(@"NSGlassEffectView"); // by name, so older SDKs build this too
  if (!Glass) return NO;
  for (NSWindow *win in NSApp.windows) {
    if (![NSStringFromClass(win.class) containsString:@"Canvas"]) continue;
    NSRect f = win.frame;
    if (fabs(f.origin.x - want.origin.x) > 1.5 || fabs(f.origin.y - want.origin.y) > 1.5 ||
        fabs(f.size.width - want.size.width) > 1.5 || fabs(f.size.height - want.size.height) > 1.5) continue;
    NSView *drawing = win.contentView, *under = drawing.superview;
    if (!under) return NO;
    NSView *glass = objc_getAssociatedObject(win, &kGlass);
    if (!glass) {
      glass = [[Glass alloc] initWithFrame:drawing.frame];
      glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
      glass.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]; // the card's text is light
      [glass setValue:[NSColor colorWithSRGBRed:.20 green:.115 blue:.08 alpha:.74] forKey:@"tintColor"];
      [under addSubview:glass positioned:NSWindowBelow relativeTo:drawing];
      objc_setAssociatedObject(win, &kGlass, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [glass setValue:@(radius) forKey:@"cornerRadius"];
    return YES;
  }
  return NO;
}

int claude_buddy_glass(void *L) {
  long long ok = 0;
  @autoreleasepool {
    @try {
      double x = lua_tonumberx(L, 1, NULL), y = lua_tonumberx(L, 2, NULL);
      double w = lua_tonumberx(L, 3, NULL), h = lua_tonumberx(L, 4, NULL), r = lua_tonumberx(L, 5, NULL);
      double top = NSMaxY(NSScreen.screens.firstObject.frame);
      if (NSThread.isMainThread && w > 0 && h > 0) ok = place(NSMakeRect(x, top - y - h, w, h), r);
    } @catch (NSException *e) {
      NSLog(@"Claude Buddy glass: %@", e);
    }
  }
  lua_pushinteger(L, ok);
  return 1;
}
