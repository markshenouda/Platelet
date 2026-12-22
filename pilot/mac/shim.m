// pilot — macOS control shim for Blood (Accessibility, CGEvent input, window list, apps).
// Flat C ABI; Objective-C/ARC lives here so Blood stays pure.

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <Carbon/Carbon.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// ── JSON helpers ────────────────────────────────────────────────────

static void json_str(NSMutableString *out, NSString *s) {
    [out appendString:@"\""];
    NSUInteger n = s.length;
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = [s characterAtIndex:i];
        switch (c) {
            case '"': [out appendString:@"\\\""]; break;
            case '\\': [out appendString:@"\\\\"]; break;
            case '\n': [out appendString:@"\\n"]; break;
            case '\r': [out appendString:@"\\r"]; break;
            case '\t': [out appendString:@"\\t"]; break;
            default:
                if (c < 0x20) [out appendFormat:@"\\u%04x", c];
                else [out appendFormat:@"%C", c];
        }
    }
    [out appendString:@"\""];
}

static int64_t copy_out(NSMutableString *json, uint8_t *out, uint64_t cap) {
    NSData *d = [json dataUsingEncoding:NSUTF8StringEncoding];
    uint64_t n = d.length;
    if (out == NULL || cap < n + 1) return -(int64_t)(n + 1);
    memcpy(out, d.bytes, n);
    out[n] = 0;
    return (int64_t)n;
}

static NSString *clip(NSString *s, NSUInteger max) {
    if (!s) return nil;
    NSString *t = [s stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    t = [t stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
    if (t.length > max) t = [[t substringToIndex:max] stringByAppendingString:@"…"];
    return t;
}

// ── Permissions ─────────────────────────────────────────────────────

int32_t blood_mac_ax_trusted(void) { return AXIsProcessTrusted() ? 1 : 0; }

int32_t blood_mac_ax_prompt(void) {
    NSDictionary *opts = @{ (__bridge NSString *)kAXTrustedCheckOptionPrompt : @YES };
    return AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts) ? 1 : 0;
}

int32_t blood_mac_screen_trusted(void) { return CGPreflightScreenCaptureAccess() ? 1 : 0; }

int32_t blood_mac_screen_prompt(void) { return CGRequestScreenCaptureAccess() ? 1 : 0; }

// ── Apps ────────────────────────────────────────────────────────────

int32_t blood_mac_front_pid(void) {
    NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
    return app ? app.processIdentifier : 0;
}

int64_t blood_mac_app_name(int32_t pid, uint8_t *out, uint64_t cap) {
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSString *name = app.localizedName ?: @"";
    return copy_out([NSMutableString stringWithString:name], out, cap);
}

int64_t blood_mac_app_bundle(int32_t pid, uint8_t *out, uint64_t cap) {
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSString *b = app.bundleIdentifier ?: @"";
    return copy_out([NSMutableString stringWithString:b], out, cap);
}

int32_t blood_mac_activate_pid(int32_t pid) {
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app) return 0;
    return [app activateWithOptions:NSApplicationActivateAllWindows] ? 1 : 0;
}

static NSURL *pilot_app_url(NSString *n) {
    if (!n || n.length == 0) return nil;
    NSWorkspace *ws = NSWorkspace.sharedWorkspace;
    if ([n hasPrefix:@"/"]) return [NSURL fileURLWithPath:n];
    NSString *bundle = [n containsString:@"."] ? n : [n stringByAppendingString:@".app"];
    NSURL *url = [ws URLForApplicationWithBundleIdentifier:n];
    if (!url) {
        NSString *p = [@"/Applications" stringByAppendingPathComponent:bundle];
        if ([NSFileManager.defaultManager fileExistsAtPath:p]) url = [NSURL fileURLWithPath:p];
    }
    if (!url) {
        NSString *p = [@"/System/Applications" stringByAppendingPathComponent:bundle];
        if ([NSFileManager.defaultManager fileExistsAtPath:p]) url = [NSURL fileURLWithPath:p];
    }
    if (!url) {
        NSString *p = [@"/System/Applications/Utilities" stringByAppendingPathComponent:bundle];
        if ([NSFileManager.defaultManager fileExistsAtPath:p]) url = [NSURL fileURLWithPath:p];
    }
    if (!url) {
        for (NSRunningApplication *app in ws.runningApplications) {
            if (app.localizedName && [app.localizedName caseInsensitiveCompare:n] == NSOrderedSame) {
                if (app.bundleURL) { url = app.bundleURL; break; }
            }
        }
    }
    return url;
}

int32_t blood_mac_app_exists(const uint8_t *name, uint64_t len) {
    NSString *n = [[NSString alloc] initWithBytes:name length:len encoding:NSUTF8StringEncoding];
    if (!n) return 0;
    return pilot_app_url(n) ? 1 : 0;
}

int32_t blood_mac_launch_app(const uint8_t *name, uint64_t len) {
    NSString *n = [[NSString alloc] initWithBytes:name length:len encoding:NSUTF8StringEncoding];
    if (!n || n.length == 0) return 0;
    NSWorkspace *ws = NSWorkspace.sharedWorkspace;
    if ([n containsString:@"://"]) {
        NSURL *u = [NSURL URLWithString:n];
        if (!u) return 0;
        return [ws openURL:u] ? -1 : 0;
    }
    NSURL *url = pilot_app_url(n);
    if (!url) return 0;
    // Already running? Just activate the existing instance.
    NSString *bid = [NSBundle bundleWithURL:url].bundleIdentifier;
    if (bid) {
        NSArray<NSRunningApplication *> *running = [NSRunningApplication runningApplicationsWithBundleIdentifier:bid];
        if (running.count > 0) {
            NSRunningApplication *app = running.firstObject;
            [app activateWithOptions:NSApplicationActivateAllWindows];
            return app.processIdentifier;
        }
    }
    NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
    cfg.activates = YES;
    __block int32_t pid = 0;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [ws openApplicationAtURL:url configuration:cfg completionHandler:^(NSRunningApplication *app, NSError *err) {
        if (app) pid = app.processIdentifier;
        dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC));
    if (pid > 0) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        [app activateWithOptions:NSApplicationActivateAllWindows];
    }
    return pid;
}

// ── Window list ─────────────────────────────────────────────────────

int64_t blood_mac_list_windows(uint8_t *out, uint64_t cap) {
    CFArrayRef raw = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
    if (!raw) return copy_out([NSMutableString stringWithString:@"[]"], out, cap);
    NSArray *list = CFBridgingRelease(raw);
    NSMutableString *json = [NSMutableString stringWithString:@"["];
    BOOL first = YES;
    for (NSDictionary *w in list) {
        int layer = [w[(id)kCGWindowLayer] intValue];
        if (layer != 0) continue;
        NSDictionary *b = w[(id)kCGWindowBounds];
        double x = [b[@"X"] doubleValue], y = [b[@"Y"] doubleValue];
        double ww = [b[@"Width"] doubleValue], hh = [b[@"Height"] doubleValue];
        if (ww < 40 || hh < 40) continue;
        NSString *owner = w[(id)kCGWindowOwnerName] ?: @"";
        NSString *title = w[(id)kCGWindowName] ?: @"";
        int pid = [w[(id)kCGWindowOwnerPID] intValue];
        int num = [w[(id)kCGWindowNumber] intValue];
        if (!first) [json appendString:@","];
        first = NO;
        [json appendString:@"{\"pid\":"];
        [json appendFormat:@"%d,\"win\":%d,\"app\":", pid, num];
        json_str(json, owner);
        [json appendString:@",\"title\":"];
        json_str(json, clip(title, 120));
        [json appendFormat:@",\"x\":%.1f,\"y\":%.1f,\"w\":%.1f,\"h\":%.1f}", x, y, ww, hh];
    }
    [json appendString:@"]"];
    return copy_out(json, out, cap);
}

// ── Accessibility snapshot ──────────────────────────────────────────

static CFMutableArrayRef g_ax = NULL;
static AXUIElementRef g_ax_focused = NULL;

static CFTypeRef ax_copy(AXUIElementRef el, CFStringRef attr) {
    CFTypeRef v = NULL;
    AXError e = AXUIElementCopyAttributeValue(el, attr, &v);
    return e == kAXErrorSuccess ? v : NULL;
}

static NSString *ax_str(CFTypeRef v) {
    if (!v) return nil;
    CFTypeID t = CFGetTypeID(v);
    if (t == CFStringGetTypeID()) return (__bridge NSString *)v;
    if (t == CFNumberGetTypeID() || t == CFBooleanGetTypeID()) return [(__bridge id)v description];
    return nil;
}

static void ax_frame(AXUIElementRef el, double *x, double *y, double *w, double *h) {
    *x = *y = *w = *h = 0;
    CFTypeRef pv = ax_copy(el, kAXPositionAttribute);
    if (pv) {
        CGPoint p = CGPointZero;
        if (AXValueGetValue((AXValueRef)pv, kAXValueCGPointType, &p)) { *x = p.x; *y = p.y; }
        CFRelease(pv);
    }
    CFTypeRef sv = ax_copy(el, kAXSizeAttribute);
    if (sv) {
        CGSize s = CGSizeZero;
        if (AXValueGetValue((AXValueRef)sv, kAXValueCGSizeType, &s)) { *w = s.width; *h = s.height; }
        CFRelease(sv);
    }
}

static void ax_walk(NSMutableString *json, AXUIElementRef el, int depth, int *count, int max_depth, int max_nodes) {
    if (*count >= max_nodes || depth > max_depth) return;
    CFTypeRef role = ax_copy(el, kAXRoleAttribute);
    NSString *role_s = ax_str(role) ?: @"";
    if ([role_s isEqualToString:@"AXMenuBar"] || [role_s isEqualToString:@"AXMenu"] || [role_s isEqualToString:@"AXMenuBarItem"]) {
        if (role) CFRelease(role);
        return;
    }
    int id = *count + 1;
    CFArrayAppendValue(g_ax, el);
    (*count)++;
    if (id > 1) [json appendString:@","];

    CFTypeRef sub = ax_copy(el, kAXSubroleAttribute);
    CFTypeRef title = ax_copy(el, kAXTitleAttribute);
    CFTypeRef desc = ax_copy(el, kAXDescriptionAttribute);
    CFTypeRef val = ax_copy(el, kAXValueAttribute);
    CFTypeRef ph = ax_copy(el, kAXPlaceholderValueAttribute);
    CFTypeRef en = ax_copy(el, kAXEnabledAttribute);
    CFTypeRef fo = ax_copy(el, kAXFocusedAttribute);
    CFTypeRef sel = ax_copy(el, kAXSelectedAttribute);
    double x, y, w, h;
    ax_frame(el, &x, &y, &w, &h);

    [json appendFormat:@"{\"i\":%d,\"d\":%d,\"r\":", id, depth];
    json_str(json, role_s);
    if (sub) {
        NSString *ss = ax_str(sub);
        if (ss.length) { [json appendString:@",\"s\":" ]; json_str(json, ss); }
    }
    NSString *ts = ax_str(title);
    if (ts.length) { [json appendString:@",\"t\":"]; json_str(json, clip(ts, 120)); }
    NSString *ds = ax_str(desc);
    if (ds.length) { [json appendString:@",\"desc\":"]; json_str(json, clip(ds, 120)); }
    NSString *vs = ax_str(val);
    if (vs.length) { [json appendString:@",\"v\":"]; json_str(json, clip(vs, 120)); }
    NSString *ps = ax_str(ph);
    if (ps.length) { [json appendString:@",\"ph\":"]; json_str(json, clip(ps, 80)); }
    [json appendFormat:@",\"x\":%.1f,\"y\":%.1f,\"w\":%.1f,\"h\":%.1f", x, y, w, h];
    NSMutableString *flags = [NSMutableString string];
    if (en && CFGetTypeID(en) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)en)) [flags appendString:@"e"];
    if (g_ax_focused && CFEqual(el, g_ax_focused)) [flags appendString:@"f"];
    else if (!g_ax_focused && fo && CFGetTypeID(fo) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)fo)) [flags appendString:@"f"];
    if (sel && CFGetTypeID(sel) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)sel)) [flags appendString:@"s"];
    if (flags.length) { [json appendString:@",\"fl\":"]; json_str(json, flags); }
    [json appendString:@"}"];

    if (role) CFRelease(role);
    if (sub) CFRelease(sub);
    if (title) CFRelease(title);
    if (desc) CFRelease(desc);
    if (val) CFRelease(val);
    if (ph) CFRelease(ph);
    if (en) CFRelease(en);
    if (fo) CFRelease(fo);
    if (sel) CFRelease(sel);

    CFTypeRef kids = ax_copy(el, kAXChildrenAttribute);
    if (kids && CFGetTypeID(kids) == CFArrayGetTypeID()) {
        CFIndex n = CFArrayGetCount(kids);
        for (CFIndex i = 0; i < n; i++) {
            AXUIElementRef c = (AXUIElementRef)CFArrayGetValueAtIndex(kids, i);
            if (CFGetTypeID(c) != AXUIElementGetTypeID()) continue;
            ax_walk(json, c, depth + 1, count, max_depth, max_nodes);
            if (*count >= max_nodes) break;
        }
    }
    if (kids) CFRelease(kids);
}

int64_t blood_mac_ax_snapshot(int32_t pid, int32_t max_depth, int32_t max_nodes, uint8_t *out, uint64_t cap) {
    if (pid <= 0) return copy_out([NSMutableString stringWithString:@"{\"error\":\"bad pid\"}"], out, cap);
    if (g_ax) { CFRelease(g_ax); g_ax = NULL; }
    g_ax = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, 1.5f);
    if (g_ax_focused) { CFRelease(g_ax_focused); g_ax_focused = NULL; }
    CFTypeRef fe = ax_copy(app, kAXFocusedUIElementAttribute);
    if (fe && CFGetTypeID(fe) == AXUIElementGetTypeID()) {
        g_ax_focused = (AXUIElementRef)fe;
    } else if (fe) {
        CFRelease(fe);
    }

    NSMutableString *json = [NSMutableString stringWithString:@"{\"pid\":"];
    [json appendFormat:@"%d,\"app\":", pid];
    NSRunningApplication *ra = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    json_str(json, ra.localizedName ?: @"");
    [json appendString:@",\"nodes\":["];
    CFArrayAppendValue(g_ax, app);
    CFRelease(app);
    int count = 0;
    CFTypeRef kids = ax_copy((AXUIElementRef)CFArrayGetValueAtIndex(g_ax, 0), kAXChildrenAttribute);
    if (kids && CFGetTypeID(kids) == CFArrayGetTypeID()) {
        CFIndex n = CFArrayGetCount(kids);
        for (CFIndex i = 0; i < n; i++) {
            AXUIElementRef c = (AXUIElementRef)CFArrayGetValueAtIndex(kids, i);
            if (CFGetTypeID(c) != AXUIElementGetTypeID()) continue;
            ax_walk(json, c, 0, &count, max_depth, max_nodes);
            if (count >= max_nodes) break;
        }
    }
    if (kids) CFRelease(kids);
    [json appendString:@"]}"];
    return copy_out(json, out, cap);
}

static AXUIElementRef ax_at(int32_t id) {
    if (!g_ax || id < 0 || id >= (int32_t)CFArrayGetCount(g_ax)) return NULL;
    return (AXUIElementRef)CFArrayGetValueAtIndex(g_ax, id);
}

int32_t blood_mac_ax_press(int32_t id) {
    AXUIElementRef el = ax_at(id);
    if (!el) return -1;
    return (int32_t)AXUIElementPerformAction(el, kAXPressAction);
}

int32_t blood_mac_ax_action(int32_t id, const uint8_t *name, uint64_t len) {
    AXUIElementRef el = ax_at(id);
    if (!el) return -1;
    NSString *a = [[NSString alloc] initWithBytes:name length:len encoding:NSUTF8StringEncoding];
    if (!a) return -1;
    return (int32_t)AXUIElementPerformAction(el, (__bridge CFStringRef)a);
}

int32_t blood_mac_ax_set_value(int32_t id, const uint8_t *text, uint64_t len) {
    AXUIElementRef el = ax_at(id);
    if (!el) return -1;
    NSString *s = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
    if (!s) return -1;
    AXError e = AXUIElementSetAttributeValue(el, kAXValueAttribute, (__bridge CFStringRef)s);
    if (e != kAXErrorSuccess) {
        e = AXUIElementSetAttributeValue(el, kAXSelectedTextAttribute, (__bridge CFStringRef)s);
    }
    return (int32_t)e;
}

int32_t blood_mac_ax_focus(int32_t id) {
    AXUIElementRef el = ax_at(id);
    if (!el) return -1;
    AXError e = AXUIElementSetAttributeValue(el, kAXFocusedAttribute, kCFBooleanTrue);
    if (e == kAXErrorSuccess) AXUIElementSetAttributeValue(el, kAXFocusedAttribute, kCFBooleanTrue);
    return (int32_t)e;
}

// ── Synthetic input ─────────────────────────────────────────────────

// flags bitmask: 1 = cmd, 2 = shift, 4 = alt, 8 = ctrl
static CGEventFlags mac_flags(int32_t f) {
    CGEventFlags g = 0;
    if (f & 1) g |= kCGEventFlagMaskCommand;
    if (f & 2) g |= kCGEventFlagMaskShift;
    if (f & 4) g |= kCGEventFlagMaskAlternate;
    if (f & 8) g |= kCGEventFlagMaskControl;
    return g;
}

int32_t blood_mac_key(int32_t keycode, int32_t flags) {
    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGEventRef down = CGEventCreateKeyboardEvent(src, (CGKeyCode)keycode, true);
    CGEventSetFlags(down, mac_flags(flags));
    CGEventPost(kCGHIDEventTap, down);
    CFRelease(down);
    usleep(25000);
    CGEventRef up = CGEventCreateKeyboardEvent(src, (CGKeyCode)keycode, false);
    CGEventSetFlags(up, mac_flags(flags));
    CGEventPost(kCGHIDEventTap, up);
    CFRelease(up);
    if (src) CFRelease(src);
    return 0;
}

int32_t blood_mac_move(double x, double y) {
    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGEventRef e = CGEventCreateMouseEvent(src, kCGEventMouseMoved, CGPointMake(x, y), kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
    if (src) CFRelease(src);
    return 0;
}

// button: 0 left, 1 right, 2 middle
int32_t blood_mac_click(double x, double y, int32_t button, int32_t count, int32_t flags) {
    if (count < 1) count = 1;
    CGPoint p = CGPointMake(x, y);
    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGEventRef mv = CGEventCreateMouseEvent(src, kCGEventMouseMoved, p, kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap, mv);
    CFRelease(mv);
    usleep(35000);
    CGMouseButton mb = button == 1 ? kCGMouseButtonRight : (button == 2 ? kCGMouseButtonCenter : kCGMouseButtonLeft);
    CGEventType downT = button == 1 ? kCGEventRightMouseDown : kCGEventLeftMouseDown;
    CGEventType upT = button == 1 ? kCGEventRightMouseUp : kCGEventLeftMouseUp;
    for (int32_t i = 1; i <= count; i++) {
        CGEventRef d = CGEventCreateMouseEvent(src, downT, p, mb);
        CGEventSetIntegerValueField(d, kCGMouseEventClickState, i);
        CGEventSetFlags(d, mac_flags(flags));
        CGEventPost(kCGHIDEventTap, d);
        CFRelease(d);
        usleep(30000);
        CGEventRef u = CGEventCreateMouseEvent(src, upT, p, mb);
        CGEventSetIntegerValueField(u, kCGMouseEventClickState, i);
        CGEventSetFlags(u, mac_flags(flags));
        CGEventPost(kCGHIDEventTap, u);
        CFRelease(u);
        usleep(45000);
    }
    if (src) CFRelease(src);
    return 0;
}

int32_t blood_mac_drag(double x1, double y1, double x2, double y2) {
    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGPoint a = CGPointMake(x1, y1);
    CGEventRef mv = CGEventCreateMouseEvent(src, kCGEventMouseMoved, a, kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap, mv);
    CFRelease(mv);
    usleep(40000);
    CGEventRef d = CGEventCreateMouseEvent(src, kCGEventLeftMouseDown, a, kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap, d);
    CFRelease(d);
    usleep(40000);
    int steps = 14;
    for (int i = 1; i <= steps; i++) {
        double t = (double)i / (double)steps;
        CGPoint p = CGPointMake(x1 + (x2 - x1) * t, y1 + (y2 - y1) * t);
        CGEventRef m = CGEventCreateMouseEvent(src, kCGEventLeftMouseDragged, p, kCGMouseButtonLeft);
        CGEventPost(kCGHIDEventTap, m);
        CFRelease(m);
        usleep(12000);
    }
    CGEventRef u = CGEventCreateMouseEvent(src, kCGEventLeftMouseUp, CGPointMake(x2, y2), kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap, u);
    CFRelease(u);
    if (src) CFRelease(src);
    return 0;
}

// dy > 0 scrolls down (content moves up)
int32_t blood_mac_scroll(int32_t dx, int32_t dy) {
    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGEventRef e = CGEventCreateScrollWheelEvent(src, kCGScrollEventUnitLine, 2, -dy, dx);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
    if (src) CFRelease(src);
    return 0;
}

int32_t blood_mac_type(const uint8_t *utf8, uint64_t len) {
    if (len == 0) return 0;
    NSString *s = [[NSString alloc] initWithBytes:utf8 length:len encoding:NSUTF8StringEncoding];
    if (!s) return -1;
    NSPasteboard *pb = NSPasteboard.generalPasteboard;
    NSString *old = [pb stringForType:NSPasteboardTypeString];
    [pb clearContents];
    [pb setString:s forType:NSPasteboardTypeString];
    usleep(30000);
    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGEventRef down = CGEventCreateKeyboardEvent(src, (CGKeyCode)9, true);
    CGEventSetFlags(down, kCGEventFlagMaskCommand);
    CGEventPost(kCGHIDEventTap, down);
    CFRelease(down);
    usleep(25000);
    CGEventRef up = CGEventCreateKeyboardEvent(src, (CGKeyCode)9, false);
    CGEventSetFlags(up, kCGEventFlagMaskCommand);
    CGEventPost(kCGHIDEventTap, up);
    CFRelease(up);
    if (src) CFRelease(src);
    usleep(300000);
    if (old && old.length > 0) {
        [pb clearContents];
        [pb setString:old forType:NSPasteboardTypeString];
    }
    return 0;
}

// ── Screen capture (region → PNG path) ──────────────────────────────
// Uses `screencapture` so the OS handles capture permission; x,y are top-left global points.
int32_t blood_mac_capture_region(double x, double y, double w, double h, const uint8_t *path, uint64_t len) {
    NSString *p = [[NSString alloc] initWithBytes:path length:len encoding:NSUTF8StringEncoding];
    if (!p) return -1;
    NSTask *t = [[NSTask alloc] init];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/sbin/screencapture"];
    t.arguments = @[@"-x", @"-R", [NSString stringWithFormat:@"%.0f,%.0f,%.0f,%.0f", x, y, w, h], p];
    NSError *err = nil;
    if (![t launchAndReturnError:&err]) return -1;
    [t waitUntilExit];
    return t.terminationStatus == 0 ? 0 : -1;
}

// ── Microphone capture (AVAudioEngine → 16 kHz mono WAV) ────────────

@interface PilotRecorder : NSObject
@property (nonatomic, strong) AVAudioEngine *engine;
@property (nonatomic, strong) NSMutableData *pcm;
@property (nonatomic, assign) BOOL running;
@end

@implementation PilotRecorder
@end

static PilotRecorder *g_rec = nil;

int32_t blood_mac_mic_trusted(void) {
    return [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized ? 1 : 0;
}

int32_t blood_mac_mic_prompt(void) {
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized) return 1;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
        dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC));
    return [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized ? 1 : 0;
}

int32_t blood_mac_record_start(void) {
    if (g_rec && g_rec.running) return 0;
    AVAudioEngine *engine = [[AVAudioEngine alloc] init];
    AVAudioInputNode *input = engine.inputNode;
    AVAudioFormat *inFmt = [input outputFormatForBus:0];
    if (!inFmt || inFmt.sampleRate <= 0) return -1;
    AVAudioFormat *outFmt = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:16000.0 channels:1];
    PilotRecorder *rec = [[PilotRecorder alloc] init];
    rec.engine = engine;
    rec.pcm = [NSMutableData data];
    rec.running = YES;
    __block BOOL busy = NO;
    [input installTapOnBus:0 bufferSize:2048 format:inFmt block:^(AVAudioPCMBuffer *buf, AVAudioTime *when) {
        if (!rec.running || busy) return;
        busy = YES;
        AVAudioConverter *conv = [[AVAudioConverter alloc] initFromFormat:inFmt toFormat:outFmt];
        if (!conv) { busy = NO; return; }
        AVAudioFrameCount cap = (AVAudioFrameCount)(buf.frameLength * 16000.0 / inFmt.sampleRate) + 256;
        AVAudioPCMBuffer *out = [[AVAudioPCMBuffer alloc] initWithPCMFormat:outFmt frameCapacity:cap];
        NSError *e = nil;
        __block BOOL fed = NO;
        AVAudioConverterInputBlock inBlock = ^AVAudioBuffer *(AVAudioPacketCount n, AVAudioConverterInputStatus *status) {
            if (!fed) { fed = YES; *status = AVAudioConverterInputStatus_HaveData; return buf; }
            *status = AVAudioConverterInputStatus_EndOfStream; return nil;
        };
        [conv convertToBuffer:out error:&e withInputFromBlock:inBlock];
        if (out.frameLength > 0 && out.floatChannelData) {
            [rec.pcm appendBytes:out.floatChannelData[0] length:out.frameLength * sizeof(float)];
        }
        busy = NO;
    }];
    NSError *err = nil;
    if (![engine startAndReturnError:&err]) return -1;
    g_rec = rec;
    return 0;
}

int32_t blood_mac_record_stop(void) {
    if (!g_rec || !g_rec.running) return -1;
    g_rec.running = NO;
    [g_rec.engine.inputNode removeTapOnBus:0];
    [g_rec.engine stop];
    return 0;
}

int64_t blood_mac_record_samples(void) {
    if (!g_rec || !g_rec.pcm) return 0;
    return (int64_t)(g_rec.pcm.length / sizeof(float));
}

// Writes a 16 kHz mono 16-bit PCM WAV of the last recording to path.
int32_t blood_mac_record_save(const uint8_t *path, uint64_t len) {
    if (!g_rec || !g_rec.pcm) return -1;
    NSString *p = [[NSString alloc] initWithBytes:path length:len encoding:NSUTF8StringEncoding];
    if (!p) return -1;
    const float *s = (const float *)g_rec.pcm.bytes;
    NSUInteger n = g_rec.pcm.length / sizeof(float);
    NSMutableData *wav = [NSMutableData dataWithCapacity:44 + n * 2];
    uint32_t dataBytes = (uint32_t)(n * 2);
    uint32_t riff = 36 + dataBytes, sr = 16000, byteRate = 32000;
    uint16_t fmt = 1, ch = 1, align = 2, bits = 16;
    uint32_t fmtSize = 16;
    [wav appendBytes:"RIFF" length:4];
    [wav appendBytes:&riff length:4];
    [wav appendBytes:"WAVEfmt " length:8];
    [wav appendBytes:&fmtSize length:4];
    [wav appendBytes:&fmt length:2];
    [wav appendBytes:&ch length:2];
    [wav appendBytes:&sr length:4];
    [wav appendBytes:&byteRate length:4];
    [wav appendBytes:&align length:2];
    [wav appendBytes:&bits length:2];
    [wav appendBytes:"data" length:4];
    [wav appendBytes:&dataBytes length:4];
    for (NSUInteger i = 0; i < n; i++) {
        float v = s[i];
        if (v > 1.0f) v = 1.0f;
        if (v < -1.0f) v = -1.0f;
        int16_t iv = (int16_t)(v * 32767.0f);
        [wav appendBytes:&iv length:2];
    }
    return [wav writeToFile:p atomically:YES] ? 0 : -1;
}

// ── Clipboard (for paste-style typing) ──────────────────────────────

int64_t blood_mac_clipboard_read(uint8_t *out, uint64_t cap) {
    NSString *s = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString] ?: @"";
    return copy_out([NSMutableString stringWithString:s], out, cap);
}

int32_t blood_mac_clipboard_write(const uint8_t *text, uint64_t len) {
    NSString *s = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
    if (!s) return -1;
    NSPasteboard *pb = NSPasteboard.generalPasteboard;
    [pb clearContents];
    [pb setString:s forType:NSPasteboardTypeString];
    return 0;
}

// ── Small file + process helpers for the UI ─────────────────────────

int64_t blood_mac_read_file(const uint8_t *path, uint64_t plen, uint8_t *out, uint64_t cap) {
    NSString *p = [[NSString alloc] initWithBytes:path length:plen encoding:NSUTF8StringEncoding];
    if (!p) return -1;
    NSData *d = [NSData dataWithContentsOfFile:p];
    if (!d) return -1;
    uint64_t n = d.length;
    if (out == NULL || cap < n + 1) return -(int64_t)(n + 1);
    memcpy(out, d.bytes, n);
    out[n] = 0;
    return (int64_t)n;
}

int32_t blood_mac_write_file(const uint8_t *path, uint64_t plen, const uint8_t *data, uint64_t dlen) {
    NSString *p = [[NSString alloc] initWithBytes:path length:plen encoding:NSUTF8StringEncoding];
    if (!p) return -1;
    NSData *d = [NSData dataWithBytes:data length:dlen];
    return [d writeToFile:p atomically:YES] ? 0 : -1;
}

int32_t blood_mac_spawn(const uint8_t *prog, uint64_t plen, const uint8_t *a1, uint64_t a1len, const uint8_t *a2, uint64_t a2len) {
    NSString *p = [[NSString alloc] initWithBytes:prog length:plen encoding:NSUTF8StringEncoding];
    if (!p) return -1;
    NSTask *t = [[NSTask alloc] init];
    t.executableURL = [NSURL fileURLWithPath:p];
    NSMutableArray *args = [NSMutableArray array];
    if (a1 && a1len > 0) {
        NSString *s = [[NSString alloc] initWithBytes:a1 length:a1len encoding:NSUTF8StringEncoding];
        if (s) [args addObject:s];
    }
    if (a2 && a2len > 0) {
        NSString *s = [[NSString alloc] initWithBytes:a2 length:a2len encoding:NSUTF8StringEncoding];
        if (s) [args addObject:s];
    }
    t.arguments = args;
    NSString *logPath = @"/tmp/pilot-spawn.log";
    [NSFileManager.defaultManager createFileAtPath:logPath contents:nil attributes:nil];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:logPath];
    if (fh) {
        [fh seekToEndOfFile];
        t.standardOutput = fh;
        t.standardError = fh;
    }
    NSError *err = nil;
    if (![t launchAndReturnError:&err]) return -1;
    return t.processIdentifier;
}


// ── Hold-to-talk global hotkey (option+space press/release) ─────────

static volatile int32_t g_hold_presses = 0;
static volatile int32_t g_hold_releases = 0;
static EventHandlerRef g_hold_handler = NULL;
static EventHotKeyRef g_hold_ref = NULL;

static OSStatus pilot_hold_cb(EventHandlerCallRef next, EventRef ev, void *user) {
    (void)next;
    (void)user;
    UInt32 kind = GetEventKind(ev);
    if (kind == kEventHotKeyPressed) g_hold_presses = g_hold_presses + 1;
    else if (kind == kEventHotKeyReleased) g_hold_releases = g_hold_releases + 1;
    return noErr;
}

int32_t blood_mac_hold_init(void) {
    if (g_hold_ref) return 1;
    EventTypeSpec specs[2] = {
        { kEventClassKeyboard, kEventHotKeyPressed },
        { kEventClassKeyboard, kEventHotKeyReleased },
    };
    if (InstallApplicationEventHandler(pilot_hold_cb, 2, specs, NULL, &g_hold_handler) != noErr) return 0;
    EventHotKeyID hk = { .signature = 'PLTH', .id = 1 };
    if (RegisterEventHotKey((UInt32)49, (UInt32)optionKey, hk, GetApplicationEventTarget(), 0, &g_hold_ref) != noErr || !g_hold_ref) return 0;
    return 1;
}

int32_t blood_mac_hold_presses(void) { return g_hold_presses; }
int32_t blood_mac_hold_releases(void) { return g_hold_releases; }

int32_t blood_mac_key_down(int32_t keycode, int32_t flags) {
    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGEventRef down = CGEventCreateKeyboardEvent(src, (CGKeyCode)keycode, true);
    CGEventSetFlags(down, mac_flags(flags));
    CGEventPost(kCGHIDEventTap, down);
    CFRelease(down);
    if (src) CFRelease(src);
    return 0;
}

int32_t blood_mac_key_up(int32_t keycode, int32_t flags) {
    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGEventRef up = CGEventCreateKeyboardEvent(src, (CGKeyCode)keycode, false);
    CGEventSetFlags(up, mac_flags(flags));
    CGEventPost(kCGHIDEventTap, up);
    CFRelease(up);
    if (src) CFRelease(src);
    return 0;
}


int32_t blood_mac_open_url(const uint8_t *url, uint64_t len) {
    NSString *u = [[NSString alloc] initWithBytes:url length:len encoding:NSUTF8StringEncoding];
    if (!u || u.length == 0) return 0;
    NSURL *ns = [NSURL URLWithString:u];
    if (!ns) return 0;
    return [NSWorkspace.sharedWorkspace openURL:ns] ? 1 : 0;
}


double blood_mac_mouse_x(void) {
    CGEventRef e = CGEventCreate(NULL);
    if (!e) return 0.0;
    CGPoint p = CGEventGetLocation(e);
    CFRelease(e);
    return (double)p.x;
}

double blood_mac_mouse_y(void) {
    CGEventRef e = CGEventCreate(NULL);
    if (!e) return 0.0;
    CGPoint p = CGEventGetLocation(e);
    CFRelease(e);
    return (double)p.y;
}
